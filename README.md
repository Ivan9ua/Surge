# Surge 双端单文件配置

用于 Surge Mac 和 iPhone 的公开脱敏模板。[Surge.conf](Surge.conf) 是入口，[wechat.list](wechat.list) 和 [ai-extra.list](ai-extra.list) 是自有补充规则。

1. 将模板复制到私有 Surge iCloud 目录，在私有副本填写节点和订阅占位符。
2. Mac 与 iPhone 分别选择该副本。按需在两台设备安装并信任自己的 MITM CA，并在 `[Tailscale private-mesh]` 中按设备完成 Tailscale 交互登录，再验证实际加载和代表性请求。

## 维护

```bash
bash scripts/validate-public-config.sh --history
bash scripts/test-dns-sanitization.sh
bash scripts/sync-local-surge.sh "/path/to/private/Surge" --apply
```

同步时可用仓库之外的 `SURGE_ALIAS_MAP` 指定私有名称映射。没有原生 Surge 的环境执行静态检查。iCloud 同步、模块、证书信任和流量路径需要在各设备核验。[安全与泄露报告](SECURITY.md)
