// Package mobile exposes the wgtunnel (Amnezia)WG engine to iOS/macOS via gomobile bind.
// Pattern follows wireguard-apple's wireguard-go-bridge: the NEPacketTunnelProvider
// hands us the utun fd, we create the device from it and apply the config via IPC.
//
// Fail-over and DDNS recovery are driven from Swift (TunBridge app) using:
//   - StatusJSON()      — per-peer endpoint + absolute handshake time + counters
//   - ConfigInfoJSON()  — parsed interface address/DNS/MTU/peers/allowedIPs for NE settings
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
	"syscall"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
	wireproxyawg "github.com/artem-russkikh/wireproxy-awg"
	"github.com/wgtunnel/backend/bind"
	"github.com/wgtunnel/backend/log"
)

var (
	mu          sync.Mutex
	dev         *device.Device
	tunDev      tun.Device
	tunFile     *os.File // keep the dup'd fd alive; never let the GC finalizer close it
	curConfig   string   // raw config of the running tunnel, for RefreshEndpoint
	lastResolved = map[string]string{} // hostname -> last known good IP (DDNS cache)
)

// PeerStatus is one peer's health, as reported in StatusJSON.
type PeerStatus struct {
	Endpoint           string `json:"endpoint"`
	HandshakeAgeSec    int64  `json:"handshakeAgeSec"`    // -1 = never handshook
	LastHandshakeTimeSec int64 `json:"lastHandshakeTimeSec"` // absolute unix ts; 0 = never
	RxBytes            int64  `json:"rxBytes"`
	TxBytes            int64  `json:"txBytes"`
}

// Status is the JSON returned by StatusJSON.
type Status struct {
	Running bool         `json:"running"`
	Name    string       `json:"name,omitempty"`
	Error   string       `json:"error,omitempty"` // set when the dump is unusable
	Peers   []PeerStatus `json:"peers"`
}

// PeerInfo is one peer's static config data, as returned by ConfigInfoJSON.
type PeerInfo struct {
	Endpoint   string   `json:"endpoint"`
	AllowedIPs []string `json:"allowedIPs"`
}

// ConfigInfo is the parsed interface/peer data Swift needs to build
// NEPacketTunnelNetworkSettings (review finding H-2/H-3: addressing, routes,
// DNS and MTU must come from the config, never hardcoded).
type ConfigInfo struct {
	Address []string   `json:"address"`
	DNS     []string   `json:"dns"`
	MTU     int        `json:"mtu"`
	Peers   []PeerInfo `json:"peers"`
}

// usableIP reports whether a resolver answer is safe to use as a tunnel
// endpoint (review finding H-15: reject unspecified/loopback/link-local/
// multicast answers from a possibly-hostile resolver).
func usableIP(ip net.IP) bool {
	if ip == nil || ip.IsUnspecified() || ip.IsLoopback() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsMulticast() {
		return false
	}
	return true
}

// resolveEndpoints re-resolves every peer endpoint hostname in place (DDNS).
// IP literals are left untouched. The engine bind's ParseEndpoint only accepts
// IP literals (netip.ParseAddrPort — verified in amneziawg-go conn/bind_std.go
// and wgtunnel backend/bind), so resolution MUST happen here before any
// IpcSet; otherwise a config with a hostname endpoint is rejected outright.
//
// Hardening (review findings H-8/H-15, GO-1/GO-4, large4 F7/F8/F12):
//   - 3s timeout per lookup (a hung resolver must not wedge StopTunnel/StatusJSON)
//   - every answer is validated; the first usable one wins (tries all, not addrs[0])
//   - last-known-good IPs are cached per hostname and used when a lookup fails
//   - changed-detection compares against the cache, not the raw hostname string
//
// Returns changed=true if any endpoint string was rewritten. Returns an error
// only when a hostname cannot be resolved AND has no cached last-known-good.
func resolveEndpoints(dc *wireproxyawg.DeviceConfig) (bool, map[string]string, error) {
	changed := false
	staged := map[string]string{} // R3: committed to lastResolved only after the engine accepts the new endpoints
	var firstErr error
	// R2-15: ONE shared 3s budget for the whole peer loop, not 3s per peer —
	// sequential per-peer timeouts multiplied under the global mutex.
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	for i := range dc.Peers {
		p := &dc.Peers[i]
		if p.Endpoint == nil || *p.Endpoint == "" {
			continue
		}
		host, port, err := net.SplitHostPort(*p.Endpoint)
		if err != nil {
			if firstErr == nil {
				firstErr = fmt.Errorf("malformed endpoint (missing port)")
			}
			continue
		}
		if net.ParseIP(host) != nil {
			continue // IP literal, nothing to resolve
		}
		prev, hadCache := lastResolved[host]
		addrs, err := net.DefaultResolver.LookupIPAddr(ctx, host)
		var chosen string
		if err == nil {
			for _, a := range addrs {
				if usableIP(a.IP) {
					chosen = a.IP.String()
					break
				}
			}
		}
		if chosen == "" {
			// Lookup failed or returned only unusable answers: fall back to the
			// last known good IP for this host, if we have one.
			if hadCache {
				chosen = prev
			} else {
				if firstErr == nil {
					firstErr = fmt.Errorf("resolve failed and no cached IP")
				}
				continue
			}
		}
		// R2-14: changed-detection compares against the last-known-good cache
		// (what the engine actually runs), not the raw hostname string.
		*p.Endpoint = net.JoinHostPort(chosen, port)
		if hadCache && chosen == prev {
			continue // engine already runs this IP — no IPC set needed
		}
		staged[host] = chosen
		changed = true
	}
	return changed, staged, firstErr
}

// commitResolved merges staged endpoint resolutions into the last-known-good
// cache. Round-3 regression fix (flash F-9): call only AFTER the engine accepted
// the rewritten endpoints (successful start/apply/refresh). On failure the cache
// must keep the old values, otherwise the next refresh sees "no change" and the
// update is never applied. Caller must hold mu.
func commitResolved(staged map[string]string) {
	for h, ip := range staged {
		lastResolved[h] = ip
	}
}

// ConfigInfoJSON parses a config and returns the interface/peer data Swift
// needs to build NEPacketTunnelNetworkSettings. Endpoints are resolved with
// the same hardened resolver path as StartTunnel/ApplyConfig. Never fails
// hard on resolution: unresolvable peers are reported with their raw endpoint
// so the caller can decide; parse errors ARE returned as an error JSON field.
func ConfigInfoJSON(config string) string {
	mu.Lock()
	defer mu.Unlock()
	info := ConfigInfo{Address: []string{}, DNS: []string{}, Peers: []PeerInfo{}}
	conf, err := wireproxyawg.ParseConfigString(config)
	if err != nil {
		b, _ := json.Marshal(map[string]string{"error": "parse config failed"})
		return string(b)
	}
	_, staged, _ := resolveEndpoints(conf.Device) // best-effort; cache warms here too
	commitResolved(staged)
	for _, a := range conf.Device.Address {
		info.Address = append(info.Address, a.String())
	}
	for _, d := range conf.Device.DNS {
		info.DNS = append(info.DNS, d.String())
	}
	info.MTU = conf.Device.MTU
	if info.MTU == 0 {
		info.MTU = 1420
	}
	for _, p := range conf.Device.Peers {
		pi := PeerInfo{AllowedIPs: []string{}}
		if p.Endpoint != nil {
			pi.Endpoint = *p.Endpoint
		}
		for _, ip := range p.AllowedIPs {
			pi.AllowedIPs = append(pi.AllowedIPs, ip.String())
		}
		info.Peers = append(info.Peers, pi)
	}
	b, _ := json.Marshal(info)
	return string(b)
}

// StartTunnel parses a WireGuard/AmneziaWG config and starts the tunnel on the utun
// file descriptor supplied by NEPacketTunnelProvider (tunFd is the raw fd number).
// The fd is dup'd first (review finding F-11/F-15): the extension owns the
// original, Go owns the copy, and no error path can close the extension's fd.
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
	_, staged, resErr := resolveEndpoints(conf.Device)
	if resErr != nil {
		return fmt.Errorf("resolve endpoints: %w", resErr)
	}
	mtu := conf.Device.MTU
	if mtu == 0 {
		mtu = 1420
	}
	fdDup, err := syscall.Dup(tunFd)
	if err != nil {
		return fmt.Errorf("dup tun fd: %w", err)
	}
	tunFile = os.NewFile(uintptr(fdDup), "utun")
	t, err := tun.CreateTUNFromFile(tunFile, mtu)
	if err != nil {
		tunFile.Close()
		tunFile = nil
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
	commitResolved(staged)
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
	if tunFile != nil {
		tunFile.Close()
		tunFile = nil
	}
	curConfig = ""
}

// ApplyConfig switches the running tunnel to a different config via IPC set.
// The utun interface stays up the whole time (make-before-break): no stop/start
// gap, so no plaintext window. Interface addressing is unchanged — fallbacks
// must share the primary's interface addresses (typical for one provider's
// server fleet). Hostname endpoints are re-resolved at apply time (DDNS
// recovery on every switch, incl. fail-back to the primary). Peers are fully
// replaced (replace_peers=true) so a config with different peer keys swaps
// cleanly instead of accumulating peers. Resolution is validated BEFORE the
// IpcSet, so a failed resolve leaves the running config untouched. Returns an
// error if no tunnel is running or the config is bad.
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
	_, staged, resErr := resolveEndpoints(conf.Device)
	if resErr != nil {
		return fmt.Errorf("resolve endpoints: %w", resErr)
	}
	ipcRequest, err := wireproxyawg.CreateIPCRequest(conf.Device, true)
	if err != nil {
		return fmt.Errorf("create ipc request: %w", err)
	}
	if err := dev.IpcSet(ipcRequest.IpcRequest); err != nil {
		return fmt.Errorf("ipc set: %w", err)
	}
	curConfig = config
	commitResolved(staged)
	return nil
}

// RefreshEndpoint re-resolves every peer endpoint hostname (DDNS recovery) and
// IPC-sets the updated endpoints. No-op for peers whose endpoint is an IP
// literal or whose resolved IP is unchanged (compared against the last-known-
// good cache, not the raw hostname string). On resolution failure the running
// config is left untouched (abort before IpcSet).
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
	changed, staged, err := resolveEndpoints(conf.Device)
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
	commitResolved(staged)
	return nil
}

// StatusJSON returns a small JSON status document for the app UI and the
// fail-over coordinator: running state plus per-peer endpoint, ABSOLUTE
// last-handshake time (so Swift can verify a handshake happened AFTER a
// config apply — review finding H-1), handshake age and byte counters.
// An unusable dump (IpcGet error or zero peers on a running device) is
// reported via the error field so Swift treats it as a fault, not as healthy.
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
		st.Error = "ipc get failed"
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
				cur.LastHandshakeTimeSec = ts
				cur.HandshakeAgeSec = now - ts
			}
		case cur != nil && strings.HasPrefix(line, "rx_bytes="):
			cur.RxBytes, _ = strconv.ParseInt(strings.TrimPrefix(line, "rx_bytes="), 10, 64)
		case cur != nil && strings.HasPrefix(line, "tx_bytes="):
			cur.TxBytes, _ = strconv.ParseInt(strings.TrimPrefix(line, "tx_bytes="), 10, 64)
		}
	}
	if len(st.Peers) == 0 {
		st.Error = "no peers in status dump"
	}
	b, _ := json.Marshal(st)
	return string(b)
}
