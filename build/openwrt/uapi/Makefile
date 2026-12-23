include $(TOPDIR)/rules.mk

PKG_NAME:=uapi
PKG_VERSION:=4.1.1
PKG_RELEASE:=1

PKG_SOURCE:=$(PKG_NAME)-$(PKG_VERSION).tar.gz
PKG_SOURCE_URL:=https://codeload.github.com/openwrt-iac/uapi/tar.gz/v$(PKG_VERSION)?
PKG_HASH:=skip

PKG_MAINTAINER:=Guy Godfroy <guy.godfroy@gugod.fr>
PKG_LICENSE:=MIT
PKG_LICENSE_FILES:=LICENSE

include $(INCLUDE_DIR)/package.mk

# uapi 4.x reads disabled 'true' on an interface as netifd applies it since e97e36f, which was
# committed on 2026-07-17.
define Package/uapi
  SECTION:=admin
  CATEGORY:=Administration
  TITLE:=HTTP REST API for uci and ubus
  URL:=https://github.com/openwrt-iac/uapi
  PKGARCH:=all
  DEPENDS:=+rpcd-mod-iwinfo +ucode +ucode-mod-digest +ucode-mod-fs +ucode-mod-io \
    +ucode-mod-log +ucode-mod-ubus +ucode-mod-uci +uhttpd +uhttpd-mod-ucode
  EXTRA_DEPENDS:=netifd (>=2026.07.17)
endef

define Package/uapi/description
  uapi translates HTTP REST verbs into ubus and uci operations, as a
  backend for Infrastructure-as-Code tools such as Terraform. It runs
  inside uhttpd as a ucode handler, with no daemon of its own, and
  serves curated endpoints under /api/v4/ plus a raw uci passthrough.
  Each write stages, commits and reloads in one transaction.
endef

define Package/uapi/conffiles
/etc/config/uapi
endef

# uhttpd serves the spec uncompressed and the handler reads it whole, so it is
# installed without whitespace. The tool fails unless the copy parses to the
# same JSON value.
define Build/Compile
	$(STAGING_DIR_HOST)/bin/python3 $(PKG_BUILD_DIR)/tools/compact_json.py \
		$(PKG_BUILD_DIR)/build/openapi.json $(PKG_BUILD_DIR)/openapi.json
endef

define Package/uapi/install
	$(INSTALL_DIR) $(1)/usr/share/uapi/lib
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/src/lib/*.uc $(1)/usr/share/uapi/lib/

	$(INSTALL_DIR) $(1)/usr/share/uapi/resources
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/src/resources/*.uc $(1)/usr/share/uapi/resources/

	$(INSTALL_DIR) $(1)/usr/share/uapi/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/src/main.uc $(PKG_BUILD_DIR)/src/raw.uc \
		$(1)/usr/share/uapi/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/openapi.json $(PKG_BUILD_DIR)/VERSION \
		$(1)/usr/share/uapi/

	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/cli/uapi-token $(1)/usr/bin/

	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/uapi $(1)/etc/config/

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/99-uapi $(1)/etc/uci-defaults/
endef

define Package/uapi/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
restart_uhttpd() {
# uhttpd-mod-ucode compiles the handler when uhttpd starts and keeps it in
# memory. A reload does not read it again, so an upgrade needs a restart.
# The enabled guard keeps a disabled uhttpd stopped.
enabled=0
/etc/init.d/uhttpd enabled && enabled=1
[ "$$enabled" = 1 ] && /etc/init.d/uhttpd stop >/dev/null 2>&1
# Clear the runtime state that a reboot clears too, while no request runs.
# The purge removes only directories that root owns. uapi recreates them on
# the next request.
find /var/run/uapi-* /tmp/uapi-* -maxdepth 0 -type d -user 0 -exec rm -rf {} \; 2>/dev/null
[ "$$enabled" = 1 ] || return 0
/etc/init.d/uhttpd start >/dev/null 2>&1
# uhttpd exits within a second when it cannot load a plugin. apk can install a
# uhttpd-mod-ucode from a feed that was built after the uhttpd of the image.
sleep 1
running=$$(ubus call service list '{"name":"uhttpd"}' 2>/dev/null | \
	jsonfilter -e '@.uhttpd.instances.*.running' 2>/dev/null)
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
}
# LuCI and uapi run apk under uhttpd. When uhttpd stops, procd kills every
# process of its cgroup: apk, and this script before it starts uhttpd again.
# So leave the cgroup, and wait for apk to end and for its caller to answer.
# The caller can run apk again, so the restart holds the lock of apk.
if grep -q '/services/uhttpd' /proc/self/cgroup 2>/dev/null; then
	(
		echo 0 > /sys/fs/cgroup/cgroup.procs
		exec 9>>/lib/apk/db/lock
		until sleep 2; ! pidof apk && flock -n 9; do :; done
		restart_uhttpd | logger -t uapi -p daemon.err
	) </dev/null >/dev/null 2>&1 &
else
	restart_uhttpd
fi
exit 0
endef

define Package/uapi/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
for prefix in $$(uci -q get uhttpd.main.ucode_prefix); do
	case "$$prefix" in
	*=/usr/share/uapi/main.uc)
		uci -q del_list uhttpd.main.ucode_prefix="$$prefix"
		;;
	esac
done
uci -q commit uhttpd
/etc/init.d/uhttpd enabled || exit 0
# The reload stops uhttpd too, because the change of ucode_prefix changes its
# command. See the postinst.
if grep -q '/services/uhttpd' /proc/self/cgroup 2>/dev/null; then
	(
		echo 0 > /sys/fs/cgroup/cgroup.procs
		exec 9>>/lib/apk/db/lock
		until sleep 2; ! pidof apk && flock -n 9; do :; done
		/etc/init.d/uhttpd reload
	) </dev/null >/dev/null 2>&1 &
else
	/etc/init.d/uhttpd reload >/dev/null 2>&1
fi
exit 0
endef

$(eval $(call BuildPackage,uapi))
