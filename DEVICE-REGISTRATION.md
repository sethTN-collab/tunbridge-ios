# TunBridge — devices to register in the ADP portal (team 964JR8UN53)

Portal: developer.apple.com → Certificates, Identifiers & Profiles → **Devices** → **+**.
- iPhone/iPad: Platform iOS → Device ID = **UDID** (Finder sidebar when connected, or `idevice_id -l` with libimobiledevice; Settings→General→About→scroll for older iOS).
- Mac: Platform macOS → Device ID = **Hardware UUID** (`system_profiler SPHardwareDataType | grep 'Hardware UUID'`). The portal field is labeled UDID; for Macs paste the hardware UUID (the mini's UUID was already auto-registered by Xcode).

## Macs (prefilled where known)

| Name | Platform | Device ID (hardware UUID) | Serial |
|---|---|---|---|
| mini (Mac mini, Vibe host) | macOS | 67C2A686-86B6-5FA3-9A1D-14D2A62CE9E1 | RG2Y434N17 |
| air (bmw-macbookair) | macOS | <run on air: system_profiler SPHardwareDataType \| grep 'Hardware UUID'> | <serial> |
| neo (Martha's MacBook) | macOS | <run on neo> | <serial> |
| <4th mac> | macOS | <uuid> | <serial> |

## iPads (4) / iPhones (2)

| Device | UDID | Notes |
|---|---|---|
| bmwtablet (iPad, WG .27) | <udid> | |
| mhwtablet (iPad) | <udid> | |
| iPad 3 | <udid> | |
| iPad 4 | <udid> | |
| iPhone 1 | <udid> | |
| iPhone 2 | <udid> | |

iOS device tests need the UDID registered for development profiles.
