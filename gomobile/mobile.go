// Package mobile exposes the wgtunnel (Amnezia)WG engine to iOS via gomobile bind.
// Pattern follows wireguard-apple's wireguard-go-bridge: the NEPacketTunnelProvider
// hands us the utun fd, we create the device from it and apply the config via IPC.
//
// Fail-over and DDNS recovery are driven from Swift (TunBridge app) using:
//   - StatusJSON()      — per-peer endpoint + handshake age + counters
//   - RefreshEndpoint() — re-resolve peer hostnames (DDNS recovery) and IPC-set
//   - ApplyConfig()     — swap to a different tunnel config via IPC set, WITHOUT
//                         tearing down the utun interface (no stop/start gap)
package mobile

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	wireproxyawg "github.com/artem-russkikh/wireproxy-awg"
	"github.com/wgtunnel/backend/bind"
	"github.com/wgtunnel/backend/log"
)

var (
	mu        sync.Mutex
	dev       *device.Device
	tunDev    tun.Device
	curConfig string // raw config of the running tunnel, for RefreshEndpoint
)

// PeerStatus is one peer's health, as reported in StatusJSON.
type PeerStatus struct {
	Endpoint        string `json:"endpoint"`
	HandshakeAgeSec int64  `json:"handshakeAgeSec"` // -1 = never handshook
	RxBytes         int64  `json:"rxBytes"`
	TxBytes         int64  `json:"txBytes"`
}

// Status is the JSON returned by StatusJSON.
type Status struct {
	Running bool         `json:"running"`
	Name    string       `json:"name,omitempty"`
	Peers   []PeerStatus `json:"peers"`
}

// resolveEndpoints re-resolves every peer endpoint hostname in place (DDNS).
// IP literals are left untouched. The engine bind's ParseEndpoint only accepts
// IP literals (netip.ParseAddrPort — verified in amneziawg-go conn/bind_std.go
// and wgtunnel backend/bind), so resolution MUST happen here before any
// IpcSet; otherwise a config with a hostname endpoint is rejected outright.
// Returns changed=true if any endpoint string was rewritten.
func resolveEndpoints(dc *wireproxyawg.DeviceConfig) (bool, error) {
	changed := false
	for i := range dc.Peers {
		p := &dc.Peers[i]
		if p.Endpoint == nil || *p.Endpoint == "" {
			continue
		}
		host, port, err := net.SplitHostPort(*p.Endpoint)
		if err != nil {
			continue
		}
		if net.ParseIP(host) != nil {
			continue // IP literal, nothing to resolve
		}
		addrs, err := net.DefaultResolver.LookupIPAddr(context.Background(), host)
		if err != nil || len(addrs) == 0 {
			return changed, fmt.Errorf("resolve %s: %w", host, err)
		}
		newEndpoint := net.JoinHostPort(addrs[0].IP.String(), port)
		if newEndpoint != *p.Endpoint {
			*p.Endpoint = newEndpoint
			changed = true
		}
	}
	return changed, nil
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
	if _, err := resolveEndpoints(conf.Device); err != nil {
		return fmt.Errorf("resolve endpoints: %w", err)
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
	logger := log.WithTag("TunBridgeMobile").DeviceLogger()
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
	curConfig = config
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
	curConfig = ""
}

// ApplyConfig switches the running tunnel to a different config via IPC set.
// The utun interface stays up the whole time (make-before-break): no stop/start
// gap, so no plaintext window. Interface addressing is unchanged — fallbacks
// must share the primary's interface addresses (typical for one provider's
// server fleet). Hostname endpoints are re-resolved at apply time (DDNS
// recovery on every switch, incl. fail-back to the primary). Peers are fully
// replaced (replace_peers=true) so a config with different peer keys swaps
// cleanly instead of accumulating peers. Returns an error if no tunnel is
// running or the config is bad.
func ApplyConfig(config string) error {
	mu.Lock()
	defer mu.Unlock()
	if dev == nil {
		return fmt.Errorf("no tunnel running")
	}
	conf, err := wireproxyawg.ParseConfigString(config)
	if err != nil {
		return fmt.Errorf("parse config: %w", err)
	}
	if _, err := resolveEndpoints(conf.Device); err != nil {
		return fmt.Errorf("resolve endpoints: %w", err)
	}
	ipcRequest, err := wireproxyawg.CreateIPCRequest(conf.Device, true)
	if err != nil {
		return fmt.Errorf("create ipc request: %w", err)
	}
	if err := dev.IpcSet(ipcRequest.IpcRequest); err != nil {
		return fmt.Errorf("ipc set: %w", err)
	}
	curConfig = config
	return nil
}

// RefreshEndpoint re-resolves every peer endpoint hostname (DDNS recovery) and
// IPC-sets the updated endpoints. No-op for peers whose endpoint is an IP
// literal. Returns an error if any hostname fails to resolve; the caller
// decides whether that means "server down" or "DNS hijacked".
func RefreshEndpoint() error {
	mu.Lock()
	defer mu.Unlock()
	if dev == nil || curConfig == "" {
		return fmt.Errorf("no tunnel running")
	}
	conf, err := wireproxyawg.ParseConfigString(curConfig)
	if err != nil {
		return fmt.Errorf("parse config: %w", err)
	}
	changed, err := resolveEndpoints(conf.Device)
	if err != nil {
		return err
	}
	if !changed {
		return nil
	}
	ipcRequest, err := wireproxyawg.CreateIPCRequest(conf.Device, false)
	if err != nil {
		return fmt.Errorf("create ipc request: %w", err)
	}
	if err := dev.IpcSet(ipcRequest.IpcRequest); err != nil {
		return fmt.Errorf("ipc set: %w", err)
	}
	return nil
}

// StatusJSON returns a small JSON status document for the app UI and the
// fail-over coordinator: running state plus per-peer endpoint, handshake age
// and byte counters, parsed from the device's uapi dump.
func StatusJSON() string {
	mu.Lock()
	defer mu.Unlock()
	st := Status{Running: dev != nil, Peers: []PeerStatus{}}
	if tunDev != nil {
		st.Name, _ = tunDev.Name()
	}
	if dev == nil {
		b, _ := json.Marshal(st)
		return string(b)
	}
	dump, err := dev.IpcGet()
	if err != nil {
		b, _ := json.Marshal(st)
		return string(b)
	}
	now := time.Now().Unix()
	var cur *PeerStatus
	seenDeviceKey := false
	for _, line := range strings.Split(dump, "\n") {
		line = strings.TrimSpace(line)
		switch {
		case strings.HasPrefix(line, "public_key="):
			if !seenDeviceKey {
				seenDeviceKey = true // device's own key, not a peer
				continue
			}
			st.Peers = append(st.Peers, PeerStatus{HandshakeAgeSec: -1})
			cur = &st.Peers[len(st.Peers)-1]
		case cur != nil && strings.HasPrefix(line, "endpoint="):
			cur.Endpoint = strings.TrimPrefix(line, "endpoint=")
		case cur != nil && strings.HasPrefix(line, "last_handshake_time_sec="):
			if ts, err := strconv.ParseInt(strings.TrimPrefix(line, "last_handshake_time_sec="), 10, 64); err == nil && ts > 0 {
				cur.HandshakeAgeSec = now - ts
			}
		case cur != nil && strings.HasPrefix(line, "rx_bytes="):
			cur.RxBytes, _ = strconv.ParseInt(strings.TrimPrefix(line, "rx_bytes="), 10, 64)
		case cur != nil && strings.HasPrefix(line, "tx_bytes="):
			cur.TxBytes, _ = strconv.ParseInt(strings.TrimPrefix(line, "tx_bytes="), 10, 64)
		}
	}
	b, _ := json.Marshal(st)
	return string(b)
}
