#
# Copyright (C) 2026 Arthur97172 <Arthur97172@users.noreply.github.com>
#
# This is free software, licensed under the GNU General Public License v3.0
# (SPDX: GPL-3.0-only).
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-fileassistant
PKG_VERSION:=2.1.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-3.0-only
PKG_LICENSE_FILES:=LICENSE
PKG_MAINTAINER:=Arthur97172 <Arthur97172@users.noreply.github.com>

LUCI_TITLE:=LuCI File Assistant with package installer
LUCI_DEPENDS:=+luci-base +ucode +ucode-mod-fs
LUCI_PKGARCH:=all
LUCI_MAINTAINER:=Arthur97172 <Arthur97172@users.noreply.github.com>
LUCI_URL:=https://github.com/Arthur97172/luci-app-fileassistant

# Keep the translation package on the same version as the app package.
PKG_PO_VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)

# LuCI minifies CSS with csstidy 1.3 (2005), which rewrites modern syntax
# (custom properties, env(), grid). Ship the sources as tested instead.
LUCI_MINIFY_CSS:=0
LUCI_MINIFY_JS:=0

define Package/luci-app-fileassistant/conffiles
/etc/fileassistant.json
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
