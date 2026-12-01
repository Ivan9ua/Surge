# 安全策略

本仓库是公开的 Surge 脱敏模板仓库。任何代理地址、订阅链接、PSK、MTProto secret、远程控制密码、令牌、MITM 证书、Keystore Base64、Keystore 密码或私钥材料都不得提交。

## 提交前检查

```bash
(for script in scripts/*.sh; do bash -n "$script" || exit 1; done)
bash scripts/validate-public-config.sh --history
bash scripts/test-dns-sanitization.sh
surge-cli --check Surge.conf
```

本地真实配置仅能通过 `scripts/sync-local-surge.sh <目录> --apply` 同步。该脚本先在临时目录脱敏并校验，校验失败时不会覆盖仓库文件。私有节点名称与订阅策略组名称通过保存在仓库之外的 `$HOME/.config/surge-public-sync/aliases.map`（或 `SURGE_ALIAS_MAP`）映射为公开别名，并由校验脚本的严格公开白名单与中性图标规则强制把关，避免任何厂商、节点或机场命名线索进入公开仓库。

当前只允许一份独立的 `Surge.conf`。不得把已归档的设备入口、分离配置、`.iosinterface`、备份目录或诊断原始输出复制入库；在线 `wechat.list` 与 `ai-extra.list` 在仓库独立维护。脚本不会从旧入口自动回退，也不会在源文件缺失时复用陈旧模板。

`quic-reject.list` 已彻底弃用并从仓库删除，不得重新加入该文件或恢复未经实测批准的 UDP 443 硬拒绝。发布时同时验证 `Surge.conf` 无旧引用、`quic-reject.list` 不存在以及旧 Mac `[Testing]` 段未被恢复。

共用 CA 时，私钥材料只保存在私有配置，两端仍须分别安装和信任证书。只在确认当前 CA 信任正常并备份后清理旧 CA，不能按名称包含 Surge 就批量删除钥匙串内容。

路由语义应与最新本地一致，但节点、订阅、个人 DNS 必须脱敏，证书与控制器凭据必须删除。更新路由断言不等于放宽凭据检查。设备模块、证书信任和策略选择须分别核验；PR 不附私人备份、设备标识、节点列表或原始连接日志。

历史重写或分支清理后，检查所有固定版本的远程规则 URL；它们必须指向 `main` 或受保护发布分支中仍可达的提交，不能继续依赖失去引用的旧对象。

## 泄露响应

如果凭据曾进入任何 Git 提交：

1. 立即轮换对应凭据或证书。
2. 检查所有分支、标签、PR 和 Fork 是否仍可访问旧对象。
3. 使用 `git filter-repo` 或干净根提交重写历史。
4. 强制更新远端后重新扫描完整历史。
5. 通知已有克隆的使用者重新克隆，不要把旧历史推回远端。

即使当前 `main` 已脱敏，旧 PR 引用和缓存仍可能保留敏感提交；仅强推 `main` 不足以清除，应在轮换凭据后按 GitHub 官方流程申请清理 PR 引用与缓存。

不要在 Issue 或 PR 中粘贴真实凭据。安全问题请通过 GitHub 仓库所有者的私密联系方式报告。
