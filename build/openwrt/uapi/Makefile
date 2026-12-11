include $(TOPDIR)/rules.mk

PKG_NAME:=uapi
PKG_VERSION:=$(shell sed 's/-/_/g' $(CURDIR)/files/VERSION)
PKG_RELEASE:=1

PKG_LICENSE:=MIT
PKG_MAINTAINER:=Guy Godfroy <guy.godfroy@gugod.fr>

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)

include $(INCLUDE_DIR)/package.mk

# uapi 4.x supports OpenWrt main and the release cut from it, and not 25.12. netifd e97e36f
# (committed 2026-07-17) is in main and not in 25.12, whose netifd is 2026.02.26~cbb83a18, so apk
# refuses this package on 25.12, and an upgrade there keeps 3.x.
define Package/uapi
  SECTION:=admin
  CATEGORY:=Administration
  TITLE:=Native HTTP REST API for OpenWrt
  URL:=https://github.com/openwrt-iac/uapi
  PKGARCH:=all
  DEPENDS:=+uhttpd +uhttpd-mod-ucode +ucode +ucode-mod-ubus +ucode-mod-uci \
           +ucode-mod-fs +ucode-mod-digest +ucode-mod-log +ucode-mod-io +rpcd-mod-iwinfo
  EXTRA_DEPENDS:=netifd (>=2026.07.17)
endef

define Package/uapi/description
  uapi translates standard HTTP REST verbs into OpenWrt ubus/uci operations,
  designed as a backend for Infrastructure-as-Code workflows such as Terraform.
  Curated endpoints under /api/v4/<domain>/... plus a generic /api/v4/raw/...
  passthrough for the long tail.
endef

# The package does not install /etc/config/uapi: at an upgrade apk writes a shipped file of /etc
# that differs on disk as <file>.apk-new, and the token store always differs. 99-uapi creates it
# from config.template. The entry stays so that the package names its own store for sysupgrade:
# for a listed conffile that the package does not ship, the build writes its path into
# /lib/upgrade/keep.d/uapi. base-files also keeps all of /etc/config/, through
# /lib/upgrade/keep.d/base-files.
define Package/uapi/conffiles
/etc/config/uapi
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Compile
endef

define Package/uapi/install
	$(INSTALL_DIR) $(1)/usr/share/uapi/lib
	$(INSTALL_DIR) $(1)/usr/share/uapi/resources
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_DIR) $(1)/etc/uci-defaults

	$(INSTALL_DATA) ./files/usr/share/uapi/main.uc      $(1)/usr/share/uapi/main.uc
	$(INSTALL_DATA) ./files/usr/share/uapi/raw.uc       $(1)/usr/share/uapi/raw.uc
	$(INSTALL_DATA) ./files/usr/share/uapi/openapi.json $(1)/usr/share/uapi/openapi.json
	$(INSTALL_DATA) ./files/usr/share/uapi/VERSION      $(1)/usr/share/uapi/VERSION
	$(INSTALL_DATA) ./files/usr/share/uapi/config.template $(1)/usr/share/uapi/config.template
	$(INSTALL_DATA) ./files/usr/share/uapi/lib/*.uc       $(1)/usr/share/uapi/lib/
	$(INSTALL_DATA) ./files/usr/share/uapi/resources/*.uc $(1)/usr/share/uapi/resources/

	$(INSTALL_BIN) ./files/usr/bin/uapi-token $(1)/usr/bin/uapi-token

	$(INSTALL_BIN)  ./files/etc/uci-defaults/99-uapi $(1)/etc/uci-defaults/99-uapi
endef

define Package/uapi/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
[ -x /etc/uci-defaults/99-uapi ] && /etc/uci-defaults/99-uapi && rm -f /etc/uci-defaults/99-uapi
# uhttpd-mod-ucode compiles main.uc at parent startup and caches the VM. A
# plain "reload" does not re-read the script, so upgrades that overwrite
# /usr/share/uapi/*.uc would otherwise keep serving the previous version's
# code until something else restarted uhttpd. Stop and start it so new code is
# in effect immediately after `apk add` / `apk upgrade uapi`, unless the
# operator disabled uhttpd, which then stays stopped.
enabled=0
/etc/init.d/uhttpd enabled && enabled=1
[ "$$enabled" = 1 ] && /etc/init.d/uhttpd stop >/dev/null 2>&1
# These hold a 24 h replay window and state that a reboot clears too, so each starts empty at an
# install or upgrade. An older uapi kept four of them in /tmp, 0755 with files 0644, and its cached
# VM writes them until the stop above. No request of the new version runs before the start below,
# so the removal deletes none of its state. Only an entry that is itself a directory owned by root
# is removed.
for d in /var/run/uapi-idempotency /var/run/uapi-metrics /var/run/uapi-ratelimit \
	/var/run/uapi-error-ring /var/run/uapi-token-update /var/run/uapi-interrupted-writes \
	/tmp/uapi-idempotency /tmp/uapi-metrics /tmp/uapi-ratelimit /tmp/uapi-error-ring; do
	find "$$d" -maxdepth 0 -type d -user 0 -exec rm -rf {} \; 2>/dev/null
done
if [ "$$enabled" = 1 ]; then
	/etc/init.d/uhttpd start >/dev/null 2>&1
	# A uhttpd that cannot load a plugin exits within a second, and procd then reports the
	# instance stopped. The feed of a release is rebuilt after it, so `apk add uapi` can pull a
	# uhttpd-mod-ucode of a newer build than the uhttpd of the image, and none of the uhttpd
	# packages pins the version of the others.
	sleep 1
	running=$$(ubus call service list '{"name":"uhttpd"}' 2>/dev/null \
		| jsonfilter -e '@.uhttpd.instances.*.running' 2>/dev/null)
	if [ -z "$$running" ] || echo "$$running" | grep -qx false; then
cat <<EOF

uapi: uhttpd is not running after its restart, so neither uapi nor LuCI answers.
  The usual cause is a uhttpd and a uhttpd-mod-* of different builds:
    apk list -I 'uhttpd*'
  Align them on the feed, then restart uhttpd:
    apk upgrade uhttpd uhttpd-mod-ubus uhttpd-mod-ucode uhttpd-mod-lua
    /etc/init.d/uhttpd restart
  The error of uhttpd is in: logread -e uhttpd

EOF
	fi
fi
# Only show the bootstrap message when no token exists yet. The token store
# is no file of the package, so it survives upgrades and remove/reinstall, and
# on second-and-later installs the operator already knows the drill.
if ! uci -q show uapi 2>/dev/null | grep -q '=token$$'; then
cat <<EOF

uapi installed. Bootstrap:
  1. Create a token:    uapi-token create --name <label> --scope '*:rw'
  2. Verify reachable:  uclient-fetch -qO - --no-check-certificate \
                          --header="Authorization: Bearer <token>" \
                          https://127.0.0.1/api/v4/system
  3. OpenAPI spec at:   /usr/share/uapi/openapi.json (also GET /api/v4/openapi.json)

Future upgrades from the project feed:
  uclient-fetch -qO /etc/apk/keys/uapi-feed.pub.pem \
    https://openwrt-iac.github.io/feed/uapi-feed.pub.pem
  echo 'https://openwrt-iac.github.io/feed/packages/all/uapi/packages.adb' > /etc/apk/repositories.d/uapi.list
  apk update && apk upgrade uapi

EOF
fi
exit 0
endef

define Package/uapi/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
uci -q del_list uhttpd.main.ucode_prefix='/api/v4=/usr/share/uapi/main.uc' || true
# Belt-and-suspenders: strip every older mount too, so removing the package cannot leave a
# prefix pointing at a main.uc that is about to disappear.
uci -q del_list uhttpd.main.ucode_prefix='/api/v3=/usr/share/uapi/main.uc' || true
uci -q del_list uhttpd.main.ucode_prefix='/api/v2=/usr/share/uapi/main.uc' || true
uci -q del_list uhttpd.main.ucode_prefix='/api/v1=/usr/share/uapi/main.uc' || true
uci -q commit uhttpd || true
/etc/init.d/uhttpd enabled && /etc/init.d/uhttpd reload || true
exit 0
endef

$(eval $(call BuildPackage,uapi))
