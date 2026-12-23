#!/bin/sh
# TunBridge macOS runtime test — run on the Mac AFTER the sysex is approved in System Settings.
# Verifies: sysex active, utun exists, routes installed, DNS via tunnel, data path through tunnel.
set -u
PASS=0; FAIL=0
ok()  { echo "PASS: $1"; PASS=$((PASS+1)); }
bad() { echo "FAIL: $1"; FAIL=$((FAIL+1)); }

echo "== 1. system extension state =="
systemextensionsctl list | grep -q "com.sethtn.tunbridge.mac.PacketTunnel" && ok "sysex registered" || bad "sysex not registered"
systemextensionsctl list | grep "com.sethtn.tunbridge.mac.PacketTunnel" | grep -q "activated" && ok "sysex activated (not waiting)" || echo "NOTE: still 'waiting for user' — approve in System Settings first"

echo "== 2. app running with seeded config =="
pgrep -f "TunBridgeMac.app" >/dev/null && ok "app running" || bad "app not running (launch: open /Applications/TunBridgeMac.app --args --seedconfig /tmp/tb-test.conf --autoconnect)"

echo "== 3. utun interface + address =="
UTUN=$(ifconfig | grep -o '^utun[0-9]*' | tail -1)
[ -n "$UTUN" ] && ok "utun present: $UTUN" || bad "no utun interface"
ifconfig "$UTUN" 2>/dev/null | grep -q "10.149.60.99" && ok "tunnel address 10.149.60.99 assigned" || bad "tunnel address missing"

echo "== 4. routes =="
netstat -rn | grep -q "10.149.60" && ok "route to 10.149.60.0/24 present" || bad "no route to 10.149.60.0/24"

echo "== 5. DNS =="
scutil --dns | grep -q "1.1.1.1" && ok "DNS 1.1.1.1 installed" || bad "DNS not installed"

echo "== 6. data path through tunnel (ping 10.149.60.1 = ss5 via WG) =="
ping -c 3 -W 2000 10.149.60.1 >/dev/null 2>&1 && ok "ping 10.149.60.1 via tunnel works" || bad "ping 10.149.60.1 failed"

echo "== 7. provider logs (last 2m) =="
log show --last 2m --predicate 'processImagePath CONTAINS "PacketTunnel"' 2>/dev/null | tail -8

echo "== RESULT: $PASS passed, $FAIL failed =="
