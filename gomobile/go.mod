module github.com/sethTN-collab/tunbridge-ios/gomobile

go 1.27.0

tool (
	golang.org/x/mobile/cmd/gobind
	golang.org/x/mobile/cmd/gomobile
)

require (
	github.com/amnezia-vpn/amneziawg-go/v3 v3.0.20260805
	github.com/artem-russkikh/wireproxy-awg v1.0.12
	github.com/wgtunnel/backend v0.0.0
)

require (
	github.com/MakeNowJust/heredoc/v2 v2.0.1 // indirect
	github.com/google/btree v1.1.3 // indirect
	github.com/miekg/dns v1.1.73 // indirect
	github.com/things-go/go-socks5 v0.1.3 // indirect
	golang.org/x/crypto v0.58.0 // indirect
	golang.org/x/exp v0.0.0-20260410095643-746e56fc9e2f // indirect
	golang.org/x/mobile v0.0.0-20240520174638-fa72addaaa1b // indirect
	golang.org/x/mod v0.41.0 // indirect
	golang.org/x/net v0.62.0 // indirect
	golang.org/x/sync v0.24.0 // indirect
	golang.org/x/sys v0.49.0 // indirect
	golang.org/x/time v0.15.0 // indirect
	golang.org/x/tools v0.51.0 // indirect
	golang.zx2c4.com/wintun v0.0.0-20230126152724-0fa3db229ce2 // indirect
	gopkg.in/ini.v1 v1.67.3 // indirect
	gvisor.dev/gvisor v0.0.0-20260224225140-573d5e7127a8 // indirect
)

replace github.com/wgtunnel/backend => ../../wgtunnel-core/backend/native/backend

replace github.com/amnezia-vpn/amneziawg-go/v3 => github.com/wgtunnel/amneziawg-go/v3 v3.0.0-20261117050704-c3061d2a7be8

replace github.com/artem-russkikh/wireproxy-awg => github.com/wgtunnel/wireproxy-awg v0.0.0-20261218185240-52c8e5e3ddb1
