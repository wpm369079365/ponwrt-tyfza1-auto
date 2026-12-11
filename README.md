# TYFZA1 固件自动构建（壳仓库）

不 fork 上游源码：CI 每次拉取 `LeoooChen/PonWRT-TYFZA1` 最新源码，现场注入定制后编译、发 Release。

## 两个变体

| 变体 | 插件 | 说明 |
|---|---|---|
| `openclash` | openclash + kms(vlmcsd) + ddns + openlist | 保留 TYFZA1 原生 PON/WiFi 硬件卸载 |
| `honk` | honk(full) + kms + ddns + openlist | **直连流量走硬件加速**，代理流走 CPU；关闭 honk 完全恢复原厂 |

## honk 变体的关键设计

1. **full 核心预编译进固件**：构建时下载 `honk-core-*-aarch64-unknown-linux-musl-full.tar.gz`（官方静态二进制，含 eBPF + 内嵌 UI），放进 `/usr/bin/honk-core`，随镜像烧录。开机即用，不需要运行 `honk-install` 联网下载——避免"内核没装导致全流量不走硬件"的问题。
2. **UI 配对修复**：`config.dae` 的 `ui` 设为 `embedded`（full 变体必须，否则 9527 面板打不开）。
3. **直连走加速的门控**：`honk-ppe-gate.sh` 三态（enable/disable/sync）：
   - honk 运行时，只放行 `mark & 0xc8000000 == 0x40000000`（honk 打的直连标记）的 established 流进硬件 flowtable；
   - 关闭 honk 时，脚本把门控刷回原厂规则，所有 established TCP/UDP 直接进硬件，**不残留任何 honk mark 判断**；
   - firewall 重载时自动 `sync`，防止状态错位。
4. **服务钩子**：honk 的 `service_started` 调 `enable`、`service_stopped` 清理 eBPF/BPF map 后调 `disable`（照搬 AN7581 已验证实现）。

## 插件来源

openclash / openlist / vlmcsd 不在官方 OpenWrt feed，构建时追加 `immortalwrt/luci` + `immortalwrt/packages` 两个源。其余（ddns 等）来自官方 feed。

## 构建触发

- 手动：`workflow_dispatch`（可指定上游 ref）
- 定时：每天北京时间 03:30 检查
- push：改本仓库 main 触发

## 已知实验性风险

- immortalwrt 的包面向 immortalwrt 定制，在 TYFZA1 的官方 OpenWrt 6.18 上可能有 API 不兼容，首次构建可能需要迭代。
- 无线客户端的 honk 分流是否正确（PE 捷径是否绕过 eBPF 打标点）必须真机验证。若分流失效，兜底方案是让无线来源的流不走硬件 flowtable。
