#!/usr/bin/env bash
# 在 CI 里 patch 上游 TYFZA1 构建脚本，使 defconfig 后叠加我们的插件配置。
# 用法: patch-build.sh <src-root> <builder-root> <variant>
set -euo pipefail

SRC="${1:?usage: patch-build.sh <src-root> <builder-root> <variant>}"
BUILDER="${2:?usage: patch-build.sh <src-root> <builder-root> <variant>}"
VARIANT="${3:?usage: patch-build.sh <src-root> <builder-root> <variant>}"

BUILD_SH="$SRC/port/scripts/build.sh"

echo "[patch-build] variant=$VARIANT"

# 幂等：已 patch 过则跳过
if grep -q 'OUR_PLUGINS_INJECT' "$BUILD_SH"; then
	echo "[patch-build] 已 patch，跳过"
	exit 0
fi

python3 - "$BUILD_SH" "$BUILDER" "$VARIANT" <<'PY'
import sys
build, builder, variant = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(build, encoding='utf-8').read()

needle = "make defconfig\n"
assert needle in s, "make defconfig not found in build.sh"

inject = f"""make defconfig
# ---- OUR_PLUGINS_INJECT ({variant}) ----
# 叠加我们的插件白名单后重新 defconfig，让依赖展开写入 .config
cat "{builder}/configs/plugins-{variant}.config" >> .config
# eBPF/BTF 内核选项（honk core 需要，官方 OpenWrt 默认可能不全开）
printf '%s\\n' \\
\t'CONFIG_BPF=y' \\
\t'CONFIG_BPF_SYSCALL=y' \\
\t'CONFIG_BPF_JIT=y' \\
\t'CONFIG_DEBUG_INFO_BTF=y' \\
\t>> .config
make defconfig
# 校验：目标插件必须真的被选中（防止幽灵符号静默丢包）
"""
if variant == 'openclash':
    inject += "for p in luci-app-openclash luci-app-vlmcsd luci-app-ddns luci-app-openlist; do\n"
else:
    inject += "for p in honk luci-app-honk luci-app-vlmcsd luci-app-ddns luci-app-openlist; do\n"
inject += """\tgrep -qx "CONFIG_PACKAGE_$p=y" .config || { echo "MISSING PLUGIN: $p" >&2; exit 1; }
done
# ---- END OUR_PLUGINS_INJECT ----
"""

s = s.replace(needle, inject, 1)
open(build, 'w', encoding='utf-8').write(s)
PY

chmod +x "$BUILD_SH"
echo "[patch-build] 完成"
