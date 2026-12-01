# 配置核对记录

更新：2026-12-01。以当前单文件 [Surge.conf](Surge.conf) 与双端 Core `6013000` 核对结果为准。参考：[Sukka 排序](https://blog.skk.moe/post/i-have-my-unique-surge-setup/)、[首条命中语义](https://manual.nssurge.com/rules/overview.html)。

## 规则数量与平台隔离

源文件 `[Rule]` 共 **38 条有效主规则**，其中 Mac 加载 38 条，iPhone 忽略 4 条 Mac 专用规则后加载 34 条。以下数量仅统计主配置。

## 规则顺序（38 条）

| 序号 | 规则 / 规则集 | 策略 / 参数 | 作用域 |
|---:|---|---|---|
| 1–2 | 元数据域名、`169.254.169.254/32` | `REJECT-NO-DROP,pre-matching`（IP 另带 `no-resolve`） | 双端 |
| 3–4 | `non_ip/reject-drop`、`domainset/reject` | `REJECT-DROP,pre-matching,extended-matching` / `REJECT,pre-matching,extended-matching` | Mac |
| 5–6 | `non_ip/reject`、`non_ip/reject-no-drop` | `REJECT` / `REJECT-NO-DROP`，均带扩展匹配 | 前者双端，后者 Mac |
| 7–10 | CDN 域名及规则集、流媒体、Telegram | `Proxy` / `Stream` / `Telegram`，均带扩展匹配 | 双端 |
| 11–15 | Apple 与 Microsoft 国内 CDN、微信下载、通用下载 | 国内 CDN 与微信下载直连，通用下载走 `Proxy`，均带扩展匹配 | 双端 |
| 16–18 | [AI 补充](ai-extra.list)、Sukka AI、Apple Intelligence | `Intelligence,extended-matching` | 双端 |
| 19–23 | `captive.apple.com`、Apple 中国区、Apple 服务、Microsoft、Global | `DIRECT` / `Apple` / `Microsoft` / `Proxy`，均带扩展匹配 | 双端 |
| 24–28 | [微信差量](wechat.list)、网易云音乐、国内、直连及内网域名 | `DIRECT`（前 4 项带扩展匹配，`lan.conf` 常规匹配） | 双端 |
| 29 | `ip/reject` | `REJECT-DROP,no-resolve` | 双端 |
| 30–33 | Telegram、流媒体、AI 和网易云音乐 IP | 对应分流策略 + `no-resolve` | 双端 |
| 34 | 微信应用包路径 | `DIRECT` | Mac |
| 35–37 | 内网和国内 IP | `DIRECT`，允许 DNS 解析 | 双端 |
| 38 | `FINAL` | `Proxy,dns-failed` | 双端 |

## 参数取舍与近期精简（2026-11-19 ~ 2026-12-01）

- **网络与 DNS**：长期关闭 IPv6（`ipv6 = false`、`ipv6-vif = disabled`）并移除 `china_ip_ipv6.conf`，消除双栈 `AAAA` 并发查询与冷解析尾延迟；保留 `udp-priority = false`。传统 DNS 将 `system` 置于首位（`dns-server = system, 223.5.5.5, 119.29.29.29`），避免公网 DNS 提前返回 `NXDOMAIN` 截断内网 Split-DNS；开启 `read-etc-hosts = true`（仅 Mac 生效）。DoH 演进为阿里 DNS + 跨厂商 360 公共 DoH（`https://doh.360.cn/dns-query`，显式引导由 Sukka Local DNS Mapping 模块提供；彻底下线易在并发下触发 `429` 的 `120.53.53.53` 与 `1.12.12.12`）。
- **节点与测速口径**：全组统一使用全局纯 HTTP `proxy-test-url`（不给单节点额外配置 `https://` `test-url`，防止热 TLS 二次请求计分不对称）；保持省略 VLESS `client-fingerprint` 与 `ecn`（默认 `auto`，兼容 `6.13.0` 原生 `apple-26` 与自适应 ECN），不用 `ech-config`（与 REALITY 互斥）。新增中转节点 `VLESS-3`（`underlying-proxy=HK`）仅置于 `Proxy` 组，严禁放入被其依赖的 `HK` 组以免形成自环。
- **`always-real-ip` 与 `skip-proxy`**：`always-real-ip` 移除两条 NXDOMAIN 死域（`musicapi.taihe.com`、`mdn.open.wo.cn`）与四个宽泛微信后缀、将 `*.126.net` 收窄为 `*.music.126.net`，并迁入纯增强模式下敏感的 6 个认证/出行/银行域名（`captive.apple.com`、`passenger.t3go.cn`、`*.ccb.com`、`wxh.wo.cn`、`*.abcchina.com`、`*.abcchina.com.cn`）；`skip-proxy` 移除 5 段历史公网 CIDR 与已迁移域名，精简为标准私网段与 `localhost`、`*.local`。
- **云元数据双层拦截**：`tun-included-routes = 169.254.169.254/32` 配合 `[IP Rewrite]`（`169.254.169.254 = reject`）及顶部两条 `pre-matching` 规则共同阻断探测，且不触发额外 DNS 解析。
- **QUIC 与微信规则**：彻底撤回四条内联 UDP 443 硬拒绝并删除仓库中已弃用的 `quic-reject.list`；`wechat.list` 按 Sukka 差量原则瘦身至 11 条纯域名规则；`ai-extra.list` 剔除 3 条被 `domainset/cdn.conf` 遮蔽条目后保持 32 条；`non_ip/neteasemusic.conf` 因实测仍有 `USER-AGENT` 命中继续保留。
- **Smart 权重与策略组**：`HK` / `TW` / `JP` / `SG` / `US` 统一为显式加引号的 `policy-priority="..."`；公开模板订阅组统一脱敏为 `Subscription` 并替换中性图标，`[Proxy]` 与订阅策略组采用外置 `aliases.map` + 公开白名单校验。
- **已清理历史项**：删除 Mac `[Testing]` 段与 `[Ponte]` 段；外迁 `[Keystore]` 与 HTTP API/MCP 管理字段（不写入公开仓库）。

## 设计边界

- CDN/下载资源类型规则靠前，可能优先于后序业务交集；`dl.wechat.com` 已显式前置至下载规则之前直连。
- `no-resolve` 作用于广告 IP 及 4 条专项 IP 规则（`ip/reject`、`ip/telegram`、`ip/stream`、`ip/ai`、`ip/neteasemusic`），避免未知海外域名在这些规则处提前同步查询本地 DNS 并短接至 `FINAL`。Mac 微信单条应用包规则 `/Applications/WeChat.app/` 置于 `ip/neteasemusic.conf` 之后、`ip/lan.conf` 之前，仅在末尾国内/内网 IP 兜底（允许解析）之后或失败时由 `FINAL,Proxy,dns-failed` 兜底。
- 除 `lan.conf` 与末尾允许解析的国内 IP 段外，全部主要域名/规则集均已统一启用 `extended-matching`，避免已知裸 IP 请求或纯 SNI 握手绕过预期策略。
- 撤销微信 UDP 443 硬拒绝不等于开启 `block-quic=adaptive` 也不代表放行全部 UDP 流量。

## 已验证结果与未验证边界

- **2026-12-01 纯增强模式收敛验证（Mac `6.13.0 Build 12960` / Core `6013000`）**：在仅开启增强模式、关闭系统代理的运行态下完成全量日志与连通性排查（零 DoH `429`/MITM/规则/代理错误），并将 `captive.apple.com` 等 6 个纯增强模式敏感域名从 `skip-proxy` 迁入 `always-real-ip`；Mac `surge-cli --check` / `reload` 及有效配置转储确认 `78` 项 `always-real-ip` 与 `10` 项 `skip-proxy` 生效。
- **2026-11-28 EGM 全量审计后修复（Mac `6.13.0 Build 12950` / Core `6013000`）**：将 `VLESS-3` 移出 `HK` 组消除策略图自环（验证 `HK` 组不再含 `VLESS-3`），恢复 `non_ip/reject-drop` / `apple_cdn` / `microsoft_cdn` / `apple_cn` 的 `,extended-matching` 及 4 条专项 IP 规则的 `,no-resolve`，下移 `/Applications/WeChat.app/` 至 `ip/neteasemusic.conf` 之后并将 `dns-server` 首项切回 `system`。Mac `surge-cli --check` / `reload` 通过，`rule explain` 实测裸 IP + SNI（`beacon.qq.com`、`telemetry.mozilla.org`、`data.grammarly.com` 命中 `REJECT-DROP`，`mesu.apple.com`、`res.cdn.office.net`、`cn.apple.com` 命中 `DIRECT`）与无效域名（至 `lan.conf` 才触发本地 DNS）全部符合预期。
- **2026-11-24 多日审计与 DNS/Smart/IPv6 调优（Mac `6.13.0 Build 12920` / iPhone `6.100.0 Build 4042`）**：验证 `12920` 用户态 `Network.framework` 栈（`tfo_heuristics_disable` 归零、`ECN` 自适应启用且零报错）与多日准确分流；移除 VLESS 单点 HTTPS `test-url` 覆写、将副 DoH 切换为 `https://doh.360.cn/dns-query`，随后确定长期关闭 IPv6（`ipv6 = false`、`ipv6-vif = disabled`）并移除 `china_ip_ipv6.conf`，Mac `surge-cli reload` 与 `diagnostics` 实测双路 DoH 全部健康。
- **2026-11-21 双端连续运行复核**：Mac `6.13.0` 与 iPhone `6.100.0`（Core `6013000`）外部规则集全部就绪，DoH 高频 429 消除；Mac `surge-cli rule explain` 与 iPhone 实测已验证裸 IP + SNI 命中 `reject-drop.conf` 与 `global.conf`、`dl.wechat.com` / `sgshort.wechat.com` / `mmbiz.qpic.cn` 命中 `DIRECT`、微信 HTTPDNS 与朋友圈广告域前置命中 `REJECT`，iPhone 扩展内存维持约 24 MB 区间。
- **仓库重建与 CI 护栏（2026-11-22 起持续增强）**：公开仓库已完成单根清理重建、防策略自环检验、脱敏边界加固、全历史扫描与 `test-dns-sanitization.sh` / `surge-cli --check` 验证，`raw.githubusercontent.com` 在线规则可正常拉取。
- **未验证边界**：本轮（2026-11-28）尚未在 iPhone 端实机核验配置重载、50 MB Network Extension 内存余量、`MITM-iPhone-CA` 信任、外部模块叠加（如 `Youtube Enhance` vs `iRingo`）以及蜂窝网络下 5 条从 `wechat.list` 剔除（仅在 `#!MACOS-ONLY` `domainset/reject.conf` 出现）的腾讯广告域在 iOS 侧的去向；亦未执行同视频/同运营商吞吐对照。历史扫描不替代各自设备上的实时配置加载与真实业务验收。
