#!/usr/bin/env bash
# 在 CI 里 patch 上游 TYFZA1 构建脚本：
#   1. 在 feeds install 之前把插件选择写进 .config（否则 immortalwrt 包不会被 install）
#   2. feeds 更新改为 update -a（否则追加的 immortalwrt feed 不会被拉取）
#   3. defconfig 后补 BTF 内核选项并硬校验插件
# 用法: patch-build.sh <src-root> <builder-root> <variant>
set -euo pipefail

SRC="${1:?usage: patch-build.sh <src-root> <builder-root> <variant>}"
BUILDER="${2:?usage: patch-build.sh <src-root> <builder-root> <variant>}"
VARIANT="${3:?usage: patch-build.sh <src-root> <builder-root> <variant>}"

# 关键：后续 build.sh 会 cd 到源码树，必须用绝对路径引用本仓库配置
BUILDER="$(cd "$BUILDER" && pwd)"
BUILD_SH="$SRC/port/scripts/build.sh"
FEEDS_SH="$SRC/scripts/prepare_luci_feeds.sh"

echo "[patch-build] variant=$VARIANT builder=$BUILDER"

if grep -q 'OUR_PLUGINS_INJECT' "$BUILD_SH"; then
	echo "[patch-build] build.sh 已 patch，跳过"
else
python3 - "$BUILD_SH" "$BUILDER" "$VARIANT" <<'PY'
import sys
build, builder, variant = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(build, encoding='utf-8').read()

feeds_line = 'sh "$PROJECT/scripts/prepare_luci_feeds.sh" "$TREE"\n'
assert feeds_line in s, 'prepare_luci_feeds.sh call not found in build.sh'

# feeds install 从 .config 读取包名，所以插件配置必须在此之前写入
pre = f"""# ---- OUR_PLUGINS_INJECT ({variant}) ----
# 先写插件选择，prepare_luci_feeds.sh 才会 install 对应 feed 包
cat "{builder}/configs/plugins-{variant}.config" >> "$TREE/.config"
# ---- END OUR_PLUGINS_INJECT PRE ----
"""
s = s.replace(feeds_line, pre + feeds_line, 1)

needle = 'make defconfig\n'
assert needle in s, 'make defconfig not found in build.sh'
post = """make defconfig
# ---- OUR_PLUGINS_INJECT POST ----
# 上游 tyfza1-boot.config 已带 CONFIG_KERNEL_DEBUG_INFO_BTF=y，
# 不额外注入 CONFIG_DEBUG_INFO_BTF（无效符号会让 target/linux 安装失败）。
# 硬校验：目标插件必须真的被选中
"""
if variant == 'openclash':
    post += "for p in luci-app-openclash luci-app-vlmcsd luci-app-ddns luci-app-openlist; do\n"
else:
    post += "for p in honk luci-app-honk luci-app-vlmcsd luci-app-ddns luci-app-openlist; do\n"
post += """	grep -qx "CONFIG_PACKAGE_$p=y" .config || { echo "MISSING PLUGIN: $p" >&2; exit 1; }
done
# ---- END OUR_PLUGINS_INJECT POST ----
"""
s = s.replace(needle, post, 1)

# world 失败时重跑 target/linux/install 并开 V=s，拿到真实错误（否则日志只有一行）
world = 'make -j"$JOBS" world\n'
assert world in s, 'make world line not found'
s = s.replace(world, '''make -j"$JOBS" world || {
\techo "=== world failed; rerun target/linux/install with V=s ===" >&2
\tmake -j1 V=s target/linux/install || true
\texit 1
}
''', 1)
open(build, 'w', encoding='utf-8').write(s)
PY
fi

if grep -q 'OUR_FEEDS_UPDATE_ALL' "$FEEDS_SH"; then
	echo "[patch-build] feeds 脚本已 patch，跳过"
else
python3 - "$FEEDS_SH" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
old = './scripts/feeds update packages luci'
assert old in s, 'feeds update line not found'
s = s.replace(old, '# OUR_FEEDS_UPDATE_ALL\n./scripts/feeds update -a', 1)
open(p, 'w', encoding='utf-8').write(s)
PY
fi

chmod +x "$BUILD_SH" "$FEEDS_SH"
echo "[patch-build] 完成"
