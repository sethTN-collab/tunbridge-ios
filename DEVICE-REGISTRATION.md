# TunBridge — devices to register in the ADP portal (team 964JR8UN53)

Portal: developer.apple.com → Certificates, Identifiers & Profiles → **Devices** → **+**.
- iPhone/iPad: Platform iOS → Device ID = **UDID** (Finder sidebar when connected, or `idevice_id -l` with libimobiledevice; Settings→General→About→scroll for older iOS).
- Mac: Platform macOS → Device ID = **Hardware UUID** (`system_profiler SPHardwareDataType | grep 'Hardware UUID'`). The portal field is labeled UDID; for Macs paste the hardware UUID (the mini's UUID was already auto-registered by Xcode).

## Macs (prefilled where known)

| Name | Platform | Device ID (hardware UUID) | Serial |
|---|---|---|---|
| mini (Mac mini, Vibe host) | macOS | 67C2A686-86B6-5FA3-9A1D-14D2A62CE9E1 | RG2Y434N17 |
| air (bmw-macbookair) | macOS | PENDING (queued fleet task pending/air/*-air-hardware-uuid.task — air asleep) | PENDING |
| neo (Martha's MacBook) | macOS | 2AD25F63-F4F1-5353-8903-F105A3F7AC5B | FPWLQR1H9C |
| mkw (mkwlaptop, Martha) | macOS | 5391A861-D01F-53B0-A87A-3DE5B1FE8009 | L6RWQX74T7 |
| tkw (tkwlaptop, Thomas) | macOS | D3DA47F7-E160-5C19-BF07-C7078062F180 | FVFGP0BBQ72X |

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
