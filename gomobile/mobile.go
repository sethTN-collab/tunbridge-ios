// Package mobile exposes the wgtunnel (Amnezia)WG engine to iOS via gomobile bind.
// Pattern follows wireguard-apple's wireguard-go-bridge: the NEPacketTunnelProvider
// hands us the utun fd, we create the device from it and apply the config via IPC.
package mobile

import (
	"encoding/json"
	"fmt"
	"os"
	"sync"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	wireproxyawg "github.com/artem-russkikh/wireproxy-awg"
	"github.com/wgtunnel/backend/bind"
	"github.com/wgtunnel/backend/log"
)

var (
	mu     sync.Mutex
	dev    *device.Device
	tunDev tun.Device
)

// Status is the JSON returned by StatusJSON.
type Status struct {
	Running bool   `json:"running"`
	Name    string `json:"name,omitempty"`
}

// StartTunnel parses a WireGuard/AmneziaWG config and starts the tunnel on the utun
// file descriptor supplied by NEPacketTunnelProvider (tunFd is the raw fd number).
func StartTunnel(config string, tunFd int) error {
	mu.Lock()
	defer mu.Unlock()
	if dev != nil {
		return fmt.Errorf("tunnel already running")
	}
	conf, err := wireproxyawg.ParseConfigString(config)
	if err != nil {
		return fmt.Errorf("parse config: %w", err)
	}
	mtu := conf.Device.MTU
	if mtu == 0 {
		mtu = 1420
	}
	// iOS: the extension owns the utun; wrap the fd it passed us.
	t, err := tun.CreateTUNFromFile(os.NewFile(uintptr(tunFd), "utun"), mtu)
	if err != nil {
		return fmt.Errorf("create tun from fd: %w", err)
	}
	logger := log.WithTag("WgtunnelMobile").DeviceLogger()
	d := device.NewDevice(t, bind.NewBind(false), logger, nil)
	ipcRequest, err := wireproxyawg.CreateIPCRequest(conf.Device, false)
	if err != nil {
		d.Close()
		return fmt.Errorf("create ipc request: %w", err)
	}
	if err := d.IpcSet(ipcRequest.IpcRequest); err != nil {
		d.Close()
		return fmt.Errorf("ipc set: %w", err)
	}
	if err := d.Up(); err != nil {
		d.Close()
		return fmt.Errorf("device up: %w", err)
	}
	dev = d
	tunDev = t
	return nil
}

// StopTunnel tears the running tunnel down. Safe to call when not running.
func StopTunnel() {
	mu.Lock()
	defer mu.Unlock()
	if dev == nil {
		return
	}
	dev.Close()
	dev = nil
	tunDev = nil
}

// StatusJSON returns a small JSON status document for the app UI.
func StatusJSON() string {
	mu.Lock()
	defer mu.Unlock()
	name := ""
	if tunDev != nil {
		name, _ = tunDev.Name()
	}
	b, _ := json.Marshal(Status{Running: dev != nil, Name: name})
	return string(b)
}
