#!/usr/bin/env bash
# 向 TYFZA1 的 OpenWrt 源码树注入 honk 包（含 full 核心预编译进固件）
#
# 用法: inject-honk.sh <openwrt-tree> <repo-root>
#   openwrt-tree : TYFZA1 的 sources/openwrt 目录
#   repo-root    : 本壳仓库根目录（提供 package/honk 源文件）
#
# 做三件事：
#   1. 把 AN7581 的 honk 包（init/config/install/Makefile）复制到源码树 package/honk
#   2. 下载 honk-core full (aarch64 musl 静态二进制) 放进包 files/，随固件编译进 /usr/bin/honk-core
#   3. 修正 config.dae 的 ui 为 embedded（full 变体必须配对，否则 Web 面板打不开）
set -euo pipefail

TREE="${1:?usage: inject-honk.sh <openwrt-tree> <repo-root>}"
ROOT="${2:?usage: inject-honk.sh <openwrt-tree> <repo-root>}"
HONK_VER="${HONK_CORE_TAG:-v0.1.0-beta.7}"
CORE_URL="https://github.com/daeuniverse/honk/releases/download/${HONK_VER}/honk-core-${HONK_VER}-aarch64-unknown-linux-musl-full.tar.gz"

echo "[inject-honk] 源码树: $TREE"
echo "[inject-honk] 核心版本: $HONK_VER"

# --- 1. 复制 honk 包源文件 -------------------------------------------------
PKG="$TREE/package/honk"
mkdir -p "$PKG/files"
cp -f "$ROOT/package/honk/Makefile"        "$PKG/Makefile"
cp -f "$ROOT/package/honk/files/honk.init"        "$PKG/files/honk.init"
cp -f "$ROOT/package/honk/files/honk.config"      "$PKG/files/honk.config"
cp -f "$ROOT/package/honk/files/honk.uci-defaults" "$PKG/files/honk.uci-defaults"
cp -f "$ROOT/package/honk/files/config.dae"       "$PKG/files/config.dae"
cp -f "$ROOT/package/honk/files/honk-install"     "$PKG/files/honk-install"

# TYFZA1 feed 没有 luci-app-honk，使用本仓库的轻量版（跳转 full 内置面板）
rm -rf "$TREE/package/luci-app-honk"
cp -a "$ROOT/package/luci-app-honk" "$TREE/package/luci-app-honk"

# --- 2. 下载 full 核心并放进 files/，随固件编译进 /usr/bin/honk-core --------
echo "[inject-honk] 下载 honk-core full 静态二进制..."
TMP=$(mktemp -d)
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

ok=0
for url in "$CORE_URL" "https://ghfast.top/$CORE_URL" "https://gh-proxy.com/$CORE_URL"; do
	echo "[inject-honk] 尝试: ${url%%//*}"
	if curl -fsSL --retry 3 --connect-timeout 15 --max-time 180 "$url" -o "$TMP/honk.tar.gz"; then
		if tar -xzf "$TMP/honk.tar.gz" -C "$TMP"; then
			core=$(find "$TMP" -name honk-core -type f -perm -u+x | head -n 1)
			if [ -n "$core" ]; then
				cp -f "$core" "$PKG/files/honk-core"
				chmod +x "$PKG/files/honk-core"
				ok=1
				break
			fi
		fi
	fi
	rm -f "$TMP/honk.tar.gz"
done
[ "$ok" = 1 ] || { echo "[inject-honk] 下载 full 核心失败" >&2; exit 1; }
echo "[inject-honk] 核心已就位: $(du -h "$PKG/files/honk-core" | cut -f1)"

# 让 Makefile 把 files/honk-core 也安装进去（改写 Package/honk/install）
if ! grep -q 'honk-core' "$PKG/Makefile"; then
python3 - "$PKG/Makefile" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
needle = '\t$(INSTALL_BIN) $(PKG_DIR)/files/honk-install $(1)/usr/bin/honk-install\n'
add = (needle
       + '\t$(INSTALL_BIN) $(PKG_DIR)/files/honk-core $(1)/usr/bin/honk-core\n'
       + '\t$(LN) honk-core $(1)/usr/bin/honk\n')
if needle in s:
    s = s.replace(needle, add, 1)
else:
    raise SystemExit('honk-install install line not found; cannot inject core')
open(p, 'w', encoding='utf-8').write(s)
PY
fi

# --- 3. config.dae ui -> embedded ----------------------------------------
if grep -qE "ui:[[:space:]]*'/etc/honk/data/doona-lite'" "$PKG/files/config.dae"; then
	sed -i "s|ui:[[:space:]]*'/etc/honk/data/doona-lite'|ui: 'embedded'|" "$PKG/files/config.dae"
	echo "[inject-honk] config.dae ui -> embedded"
fi

# --- 4. 去掉 TYFZA1 feed 里不存在的 v2ray geodata 依赖 -------------------
# full 核心内置 UI，默认配置也是全部直连，不依赖 geoip/geosite.dat。
python3 - "$PKG/Makefile" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
s = s.replace(' +v2ray-geoip +v2ray-geosite', '', 1)
s = s.replace('\t$(LN) ../v2ray/geoip.dat $(1)/usr/share/honk/geoip.dat\n', '', 1)
s = s.replace('\t$(LN) ../v2ray/geosite.dat $(1)/usr/share/honk/geosite.dat\n', '', 1)
open(p, 'w', encoding='utf-8').write(s)
PY
echo "[inject-honk] 已移除 v2ray-geoip/geosite 依赖"

echo "[inject-honk] 完成"
