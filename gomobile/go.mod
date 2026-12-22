module github.com/sethTN-collab/wgtunnel-ios/gomobile

go 1.27.0

tool (
	golang.org/x/mobile/cmd/gobind
	golang.org/x/mobile/cmd/gomobile
)

require (
	github.com/amnezia-vpn/amneziawg-go/v3 v3.0.20260805
	github.com/artem-russkikh/wireproxy-awg v0.0.0
	github.com/wgtunnel/backend v0.0.0
	golang.org/x/mobile v0.0.0
)

replace github.com/wgtunnel/backend => ../../wgtunnel-core/backend/native/backend

replace github.com/amnezia-vpn/amneziawg-go/v3 => github.com/wgtunnel/amneziawg-go/v3 v3.0.0-20261117050704-c3061d2a7be8
