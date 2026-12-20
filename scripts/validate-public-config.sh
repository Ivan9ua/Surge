#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scan_root="$repo_root"
scan_history=false
history_ref='--all'

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root)
      [[ $# -ge 2 ]] || { echo "--root 缺少目录" >&2; exit 2; }
      scan_root="$2"
      shift 2
      ;;
    --history)
      scan_history=true
      shift
      ;;
    --history-ref)
      [[ $# -ge 2 ]] || { echo "--history-ref 缺少 Git 引用" >&2; exit 2; }
      scan_history=true
      history_ref="$2"
      shift 2
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 2
      ;;
  esac
done

required_files=(Surge.conf wechat.list ai-extra.list)
for config_file in "${required_files[@]}"; do
  [[ -f "$scan_root/$config_file" ]] || { echo "缺少文件: $config_file" >&2; exit 1; }
done

fail() {
  echo "校验失败: $*" >&2
  exit 1
}

config_files=("$scan_root/Surge.conf")
all_public_files=("${config_files[@]}" "$scan_root/wechat.list" "$scan_root/ai-extra.list")
private_fields='private-key|http-api(-mcp|-tls|-web-dashboard)?|external-controller-access|wifi-access-password|http-listen|socks5-listen|wifi-access-http-auth|auth-key|pre-auth-key|node-key'
private_assignment="^[[:space:]]*((#|;|//)[[:space:]]*)?(${private_fields})[[:space:]]*="

forbidden_extension='.'q'xrewrite'
publishable_paths() {
  if [[ -e "$scan_root/.git" ]]; then
    git -C "$scan_root" ls-files -z --cached --others --exclude-standard
  else
    (cd "$scan_root" && find . \( -type f -o -type l \) -print0)
  fi
}

while IFS= read -r -d '' entry; do
  entry="${entry#./}"
  path="$scan_root/$entry"
  [[ -e "$path" || -L "$path" ]] || continue
  [[ ! -L "$path" ]] || fail "发布目录不应包含符号链接"
  case "$entry" in
    Surge.conf|wechat.list|ai-extra.list) continue ;;
    *.conf|*.dconf|*.sgmodule|*.bak|*.backup|*.old|*~|*.p12|*.pfx|*.key|*"$forbidden_extension")
      fail "发现未纳入脱敏流程的额外配置、备份或密钥文件" ;;
  esac
  if grep -aE -- '-----BEGIN ([A-Z ]+ )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16}' "$path" >/dev/null; then
    fail "额外文件含私钥材料或平台访问令牌"
  fi
  case "$entry" in
    *.md|*.txt|*.rst|*.adoc)
      if grep -aiE "(^|[^[:alnum:]_-])(${private_fields}|ca-p12|ca-passphrase|ca-keystore-name)[[:space:]]*=" "$path" >/dev/null ||
        grep -aiE "policy-path[[:space:]]*=[[:space:]]*[\"']?https?://" "$path" >/dev/null; then
        fail "文档含远程访问字段、证书引用或实际订阅地址"
      fi ;;
  esac
done < <(publishable_paths)

if grep -nE -- '-----BEGIN ([A-Z ]+ )?PRIVATE KEY-----' "${all_public_files[@]}" >/dev/null; then
  fail "发现 PEM 私钥材料"
fi

if grep -nE '(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16})' "${all_public_files[@]}" >/dev/null; then
  fail "发现疑似平台访问令牌"
fi

for config_file in "${config_files[@]}"; do
  if grep -nEi '^[[:space:]]*(ca-p12|ca-passphrase|ca-keystore-name)[[:space:]]*=|^[[:space:]]*\[Keystore\][[:space:]]*$|type[[:space:]]*=[[:space:]]*p12.*base64[[:space:]]*=' "$config_file" >/dev/null; then
    fail "$(basename "$config_file") 含 MITM Keystore、私钥或口令字段"
  fi
done

if grep -nEi "$private_assignment" "${config_files[@]}" >/dev/null; then
  fail "发现私钥或远程访问凭据字段"
fi

if grep -nEi '^[[:space:]]*secret[[:space:]]*=' "${config_files[@]}" | grep -v 'secret = 00000000000000000000000000000000' >/dev/null; then
  fail "发现非占位 MTProto secret"
fi

# 按字段检查，避免同一行的占位符掩盖真实凭据、UUID、REALITY 密钥或本机路径。
if grep -nE '/Users/' "${all_public_files[@]}" >/dev/null; then
  fail "发现本机用户目录路径"
fi

if sed -E 's/[[:space:]]*#!(MACOS|IOS)-ONLY[[:space:]]*$//' "${config_files[@]}" |
  grep -Eo '(psk|([[:alnum:]-]*password)|policy-path|username|reality-public-key|reality-short-id|addresses)[[:space:]]*=[[:space:]]*[^,]*' |
  sed -E 's/[[:space:]]*=[[:space:]]*/=/; s/[[:space:]]+$//' |
  grep -Ev '^(psk=YOUR_SNELL_PSK|([[:alnum:]-]*password)=YOUR_PROXY_PASSWORD|policy-path=YOUR_SURGE_SUBSCRIPTION_URL|username=00000000-0000-0000-0000-000000000000|reality-public-key=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA|reality-short-id=00000000|addresses=198\.51\.100\.1)$' >/dev/null; then
  fail "发现非占位代理密码、PSK、VLESS 凭据、节点地址或订阅地址"
fi

if grep -nE '^[[:space:]]*[^#;].*exec[[:space:]]*=' "${config_files[@]}" |
  grep -Ev 'exec[[:space:]]*=[[:space:]]*"/path/to/external-proxy/start-client\.sh"' >/dev/null; then
  fail "发现非占位 external exec 路径"
fi

if grep -nEi '(ss|ssr|vmess|vless|trojan|hysteria2?)://' "${config_files[@]}" >/dev/null; then
  fail "发现可导入的代理 URI"
fi

if ! grep -qE '(psk=YOUR_SNELL_PSK|password=YOUR_PROXY_PASSWORD|username=00000000-0000-0000-0000-000000000000)' "$scan_root/Surge.conf"; then
  fail "缺少受支持的代理凭据占位符"
fi
if ! awk '
  function valid_proxy(line) {
    if (line ~ /= *snell,/) {
      return line ~ /= *snell, *example\.com, *8388, *psk *= *YOUR_SNELL_PSK,/
    }
    if (line ~ /= *hysteria2,/) {
      return (line ~ /= *hysteria2, *example\.com, *443, *password *= *YOUR_PROXY_PASSWORD,/ && line ~ /(^|,)[[:space:]]*sni[[:space:]]*=[[:space:]]*example\.com([[:space:]]*(,|$|#))/)
    }
    if (line ~ /= *anytls,/) {
      return (line ~ /= *anytls, *example\.com, *443, *password *= *YOUR_PROXY_PASSWORD(,|$|[[:space:]])/ && (line !~ /(^|,)[[:space:]]*sni[[:space:]]*=/ || line ~ /(^|,)[[:space:]]*sni[[:space:]]*=[[:space:]]*example\.com([[:space:]]*(,|$|#))/))
    }
    if (line ~ /= *vless,/) {
      return (line ~ /= *vless, *example\.com, *443, *username *= *00000000-0000-0000-0000-000000000000,.*reality-public-key *= *AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA, *reality-short-id *= *00000000/ && line ~ /(^|,)[[:space:]]*sni[[:space:]]*=[[:space:]]*example\.com([[:space:]]*(,|$|#))/)
    }
    if (line ~ /= *external,/) {
      return line ~ /= *external, *exec *= *"\/path\/to\/external-proxy\/start-client\.sh",.*addresses *= *198\.51\.100\.1/
    }
    if (line ~ /= *tailscale,/) {
      return line ~ /= *tailscale, *section-name *= *[A-Za-z0-9._-]+([[:space:]]*(,|$|#))/
    }
    return 0
  }
  BEGIN { in_proxy=0; bad=0 }
  /^[[:space:]]*\[Proxy\][[:space:]]*$/ { in_proxy=1; next }
  /^[[:space:]]*\[/ { in_proxy=0 }
  {
    if (in_proxy && /^[[:space:]]*[^#;[:space:]][^=]*=/ && !valid_proxy($0)) bad=1
    if (/= *(snell|hysteria2|anytls|vless|external|tailscale),/ && !valid_proxy($0)) bad=1
  }
  END { exit bad }
' "${config_files[@]}"; then
  fail "[Proxy] 或代理示例中存在未经脱敏或未纳入校验器的代理定义"
fi
if ! awk '
  BEGIN { in_proxy=0; in_ts=0; cur_ts=""; bad=0 }
  /^[[:space:]]*\[Proxy\][[:space:]]*$/ { in_proxy=1; in_ts=0; cur_ts=""; next }
  /^[[:space:]]*\[Tailscale[[:space:]]+/ {
    in_proxy=0
    header = $0
    sub(/^[[:space:]]*\[Tailscale[[:space:]]+/, "", header)
    sub(/\][[:space:]]*$/, "", header)
    if (header !~ /^[A-Za-z0-9._-]+$/) {
      bad=1
      in_ts=1
      cur_ts=""
    } else {
      seen[header] = 1
      in_ts=1
      cur_ts=header
    }
    next
  }
  /^[[:space:]]*\[/ { in_proxy=0; in_ts=0; cur_ts=""; next }
  /^[[:space:]]*(#|;|\/\/|$)/ { next }
  in_proxy && /= *tailscale,/ {
    sn = $0
    sub(/.*section-name[[:space:]]*=[[:space:]]*/, "", sn)
    sub(/[[:space:]]*(,|$|#).*/, "", sn)
    if (sn == "" || sn !~ /^[A-Za-z0-9._-]+$/) {
      bad=1
    } else {
      need[sn] = 1
    }
  }
  in_ts {
    if ($0 ~ /^[[:space:]]*interactive-login[[:space:]]*=[[:space:]]*true[[:space:]]*$/) {
      if (cur_ts != "") has_login[cur_ts] = 1
    } else if ($0 ~ /^[[:space:]]*idle-keepalive[[:space:]]*=[[:space:]]*[1-9][0-9]*[[:space:]]*$/) {
      if (cur_ts != "") has_keepalive[cur_ts] = 1
    } else {
      bad=1
    }
  }
  END {
    for (name in need) {
      if (!(name in seen)) bad=1
    }
    for (name in seen) {
      if (!has_login[name] || !has_keepalive[name]) bad=1
    }
    exit bad
  }
' "$scan_root/Surge.conf"; then
  fail "[Tailscale] 段落缺失或包含未批准字段（须包含 interactive-login = true 与正整数 idle-keepalive）"
fi
if ! awk '
  BEGIN { sec=""; bad=0; gcount=0 }
  /^[[:space:]]*\[Proxy\][[:space:]]*$/ { sec="proxy"; next }
  /^[[:space:]]*\[Proxy Group\][[:space:]]*$/ { sec="group"; next }
  /^[[:space:]]*\[/ { sec=""; next }
  /^[[:space:]]*(#|;|\/\/|$)/ { next }
  sec == "proxy" && /=/ {
    pname = $0; sub(/=.*/, "", pname); gsub(/^[[:space:]]+|[[:space:]]+$/, "", pname)
    if ($0 ~ /underlying-proxy[[:space:]]*=/) {
      up = $0
      sub(/.*underlying-proxy[[:space:]]*=[[:space:]]*/, "", up)
      sub(/[[:space:]]*(,|$|#).*/, "", up)
      if (up != "") under[pname] = up
    }
  }
  sec == "group" && /=/ {
    gname = $0; sub(/=.*/, "", gname); gsub(/^[[:space:]]+|[[:space:]]+$/, "", gname)
    rhs = $0; sub(/^[^=]*=[[:space:]]*/, "", rhs); sub(/[[:space:]]*#!.*$/, "", rhs)
    n = split(rhs, parts, ",")
    gcount++
    groups[gcount] = gname
    lines[gcount] = n
    for (i = 2; i <= n; i++) {
      tok = parts[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
      if (tok ~ /=/) break
      members[gcount, i] = tok
    }
  }
  END {
    for (g = 1; g <= gcount; g++) {
      gn = groups[g]
      for (i = 2; i <= lines[g]; i++) {
        m = members[g, i]
        if (m != "" && (m in under) && under[m] == gn) bad=1
      }
    }
    exit bad
  }
' "$scan_root/Surge.conf"; then
  fail "存在策略组自环依赖（代理节点的 underlying-proxy 指向其所属策略组）"
fi
grep -Eq '^dns-server[[:space:]]*=[[:space:]]*system([[:space:]]*,|[[:space:]]*$)' "$scan_root/Surge.conf" || fail "dns-server 须将 system 置于首位"
grep -q 'policy-path=YOUR_SURGE_SUBSCRIPTION_URL' "$scan_root/Surge.conf" || fail "缺少订阅地址占位符"
for region in HK TW JP SG US; do
  grep -Eq "^${region}[[:space:]]*=[[:space:]]*smart,.*,[[:space:]]*policy-priority[[:space:]]*=[[:space:]]*\"[^\";,:#]+:[0-9]+([.][0-9]+)?(;[[:space:]]*[^\";,:#]+:[0-9]+([.][0-9]+)?)*\"[[:space:]]*(,|$|#!(MACOS|IOS)-ONLY[[:space:]]*$)" "$scan_root/Surge.conf" ||
    fail "Smart 地区组 $region 缺少带引号的 policy-priority 或格式不正确"
done
grep -q '^FINAL,Proxy,dns-failed$' "$scan_root/Surge.conf" || fail "共享规则缺少预期 FINAL 兜底"
if grep -qE 'List/non_ip/apple_cdn\.conf' "$scan_root/Surge.conf"; then
  fail "规则地址仍使用已废弃的 Apple CDN 路径"
fi
grep -qFx 'DOMAIN-SET,https://ruleset.skk.moe/List/domainset/cdn.conf,Proxy,extended-matching' "$scan_root/Surge.conf" || fail "CDN 域名集缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/cdn.conf,Proxy,extended-matching' "$scan_root/Surge.conf" || fail "CDN 规则集缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/stream.conf,Stream,extended-matching' "$scan_root/Surge.conf" || fail "流媒体规则集缺少扩展匹配"
grep -qFx 'DOMAIN-SET,https://ruleset.skk.moe/List/domainset/apple_cdn.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "Apple CDN 缺少直连规则或扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/microsoft_cdn.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "Microsoft CDN 缺少直连规则或扩展匹配"
grep -qFx 'DOMAIN,dl.wechat.com,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "缺少 dl.wechat.com 直连前置规则或缺少扩展匹配"
for download_type in domainset non_ip; do
  grep -qE "^.+,https://ruleset\.skk\.moe/List/$download_type/download\.conf,Proxy,extended-matching$" "$scan_root/Surge.conf" || fail "通用下载未映射到 Proxy 或缺少扩展匹配"
done
grep -qFx 'tun-included-routes = 169.254.169.254/32' "$scan_root/Surge.conf" || fail "缺少 169.254.169.254 VIF 精准纳入路由"
grep -qFx 'DOMAIN,metadata.google.internal,REJECT-NO-DROP,pre-matching' "$scan_root/Surge.conf" || fail "缺少 metadata.google.internal 预匹配拦截"
grep -qE '^IP-CIDR,169\.254\.169\.254/32,REJECT-NO-DROP,(no-resolve,pre-matching|pre-matching,no-resolve)$' "$scan_root/Surge.conf" || fail "缺少 169.254.169.254/32 预匹配拦截"
awk '
  /^\[/ { rewrite = ($0 == "[IP Rewrite]") }
  rewrite && $0 == "169.254.169.254 = reject" { found=1 }
  END { exit !found }
' "$scan_root/Surge.conf" || fail "缺少 [IP Rewrite] 169.254.169.254 拦截"
if awk '
  /^\[/ { proxy = ($0 == "[Proxy]") }
  proxy && !/^[[:space:]]*(#|;|\/\/)/ &&
    /,[[:space:]]*reality-public-key[[:space:]]*=/ && /,[[:space:]]*ech-config[[:space:]]*=/ { found=1 }
  END { exit !found }
' "$scan_root/Surge.conf"; then
  fail "REALITY 与 ECH 不能并用"
fi
if grep -Eq '^[^#;]*quic-reject\.list|^AND,.*\(PROTOCOL,UDP\).*\(DEST-PORT,443\).*REJECT' "$scan_root/Surge.conf"; then
  fail "主配置仍含已撤回的自定义 QUIC 硬拒绝"
fi

wechat_reference_regex='^RULE-SET,https://(raw\.githubusercontent\.com/Ivan9ua/Surge/([0-9a-f]{40}|main)/wechat\.list|cdn\.jsdelivr\.net/gh/Ivan9ua/Surge@([0-9a-f]{40}|main)/wechat\.list),DIRECT,(no-resolve,extended-matching|extended-matching,no-resolve|extended-matching)$'
grep -Eq "$wechat_reference_regex" "$scan_root/Surge.conf" || fail "微信统一规则未引用或缺少 extended-matching"
[[ "$(grep -cE 'Ivan9ua/Surge(@main|/[0-9a-f]{40}|@([0-9a-f]{40}|main)|/main)/wechat\.list' "$scan_root/Surge.conf")" -eq 1 ]] || fail "微信统一规则必须且只能引用一次"
if grep -Eq 'wechat-(direct|exception|ip)\.list' "$scan_root/Surge.conf"; then
  fail "共享规则仍引用旧版微信拆分规则"
fi
if grep -q '^PROTOCOL,MTProto,Telegram$' "$scan_root/Surge.conf"; then
  fail "共享规则仍含已删除的 MTProto 入站分流"
fi
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/ip/telegram.conf,Telegram,no-resolve' "$scan_root/Surge.conf" || fail "缺少 Telegram 官方 CIDR 规则或缺少 no-resolve"
domestic_ip_list=(lan domestic china_ip)
for domestic_ip in "${domestic_ip_list[@]}"; do
  grep -qFx "RULE-SET,https://ruleset.skk.moe/List/ip/$domestic_ip.conf,DIRECT" "$scan_root/Surge.conf" || fail "国内或内网 IP 兜底应允许解析: $domestic_ip"
done
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/ai.conf,Intelligence,extended-matching' "$scan_root/Surge.conf" || fail "AI 规则缺少扩展匹配"
grep -qFx 'RULE-SET,https://raw.githubusercontent.com/Ivan9ua/Surge/main/ai-extra.list,Intelligence,extended-matching' "$scan_root/Surge.conf" || fail "AI 补充引用缺失或参数异常"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/domestic.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "国内规则集缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/direct.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "直连规则集缺少扩展匹配"
grep -qFx 'DOMAIN,captive.apple.com,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "captive.apple.com 缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/apple_cn.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "Apple CN 规则集缺少直连规则或扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/apple_services.conf,Apple,extended-matching' "$scan_root/Surge.conf" || fail "Apple Services 规则集缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/microsoft.conf,Microsoft,extended-matching' "$scan_root/Surge.conf" || fail "Microsoft 规则集缺少扩展匹配"
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/global.conf,Proxy,extended-matching' "$scan_root/Surge.conf" || fail "Global 规则集缺少扩展匹配"
if ! awk '
  /^[[:space:]]*(#|;|\/\/|$)/ { next }
  { count++; if ($0 !~ /^(DOMAIN|DOMAIN-SUFFIX),[a-z0-9.-]+$/ || seen[$0]++) bad=1 }
  END { exit (bad || count != 33) }
' "$scan_root/ai-extra.list"; then
  fail "AI 补充应为33条不重复的纯域名规则"
fi
if grep -Eq '^DOMAIN(-SUFFIX)?,(copilot-proxy\.githubusercontent\.com|origin-tracker\.githubusercontent\.com|oaiusercontent\.com)$' "$scan_root/ai-extra.list"; then
  fail "AI 补充含已被前置 domainset/cdn.conf 完全遮蔽的死规则"
fi
if grep -Eq '^DOMAIN-SUFFIX,(auth0\.com|stripe\.com|([a-z0-9-]+\.)*googleapis\.com|microsoft\.com|facebook\.com|instagram\.com|whatsapp\.net)$' "$scan_root/ai-extra.list"; then
  fail "AI 补充含未经批准的宽泛共享服务"
fi
for ai_domain in \
  'DOMAIN-SUFFIX,muse.ai' \
  'DOMAIN-SUFFIX,metaaivm.com' \
  'DOMAIN-SUFFIX,copilot.microsoft.com' \
  'DOMAIN-SUFFIX,githubcopilot.com' \
  'DOMAIN-SUFFIX,manus.ai' \
  'DOMAIN,jetski-webchannel.googleapis.com' \
  'DOMAIN,cloudaicompanion.googleapis.com' \
  'DOMAIN-SUFFIX,labs.google' \
  'DOMAIN-SUFFIX,context7.com' \
  'DOMAIN-SUFFIX,perplexity.com' \
  'DOMAIN-SUFFIX,huggingface.co'; do
  grep -qFx "$ai_domain" "$scan_root/ai-extra.list" || fail "AI 补充缺少关键产品域名"
done
for ip_policy in 'reject REJECT-DROP,no-resolve' 'telegram Telegram,no-resolve' 'stream Stream,no-resolve' 'ai Intelligence,no-resolve' 'neteasemusic DIRECT,no-resolve'; do
  read -r ip_name ip_route <<< "$ip_policy"
  grep -qFx "RULE-SET,https://ruleset.skk.moe/List/ip/$ip_name.conf,$ip_route" "$scan_root/Surge.conf" || fail "专项 IP 参数与最新本地不一致: $ip_name"
done
if grep -qE '(120\.53\.53\.53|1\.12\.12\.12)/dns-query' "$scan_root/Surge.conf"; then
  fail "encrypted-dns-server 仍含已下线的 DNSPod 公共地址 (120.53.53.53 / 1.12.12.12)"
fi
if ! grep -qE '^encrypted-dns-server[[:space:]]*=.*https://doh\.360\.cn/dns-query' "$scan_root/Surge.conf"; then
  fail "encrypted-dns-server 缺少优选独立副 DoH (https://doh.360.cn/dns-query)"
fi
if grep -qE '^encrypted-dns-server[[:space:]]*=.*https://[^,[:space:]#]+/dns-query/[^,[:space:]#]+' "$scan_root/Surge.conf"; then
  fail "发现含路径令牌的私有 DoH 地址"
fi
setting_contains() {
  awk -v key="$1" -v value="$2" '
    /^[[:space:]]*\[/ { general = ($0 ~ /^[[:space:]]*\[General\][[:space:]]*$/) }
    general && $0 ~ "^[[:space:]]*" key "[[:space:]]*=" {
      sub(/^[^=]*=/, "")
      count = split($0, fields, ",")
      for (i = 1; i <= count; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", fields[i])
        if (tolower(fields[i]) == value) found = 1
      }
    }
    END { exit !found }
  ' "$scan_root/Surge.conf"
}

if setting_contains always-real-ip musicapi.taihe.com || setting_contains always-real-ip mdn.open.wo.cn; then
  fail "always-real-ip 仍残留已验证 NXDOMAIN 的失效域名"
fi
grep -qFx 'RULE-SET,https://ruleset.skk.moe/List/non_ip/neteasemusic.conf,DIRECT,extended-matching' "$scan_root/Surge.conf" || fail "网易云音乐域名规则缺少直连或扩展匹配"
if setting_contains always-real-ip '*.126.net' || ! setting_contains always-real-ip '*.music.126.net'; then
  fail "always-real-ip 须收窄为 *.music.126.net（禁止泛写 *.126.net）"
fi
for real_ip_domain in 'captive.apple.com' 'passenger.t3go.cn' '*.ccb.com' 'wxh.wo.cn' '*.abcchina.com' '*.abcchina.com.cn'; do
  if ! setting_contains always-real-ip "$real_ip_domain"; then
    fail "always-real-ip 缺少纯增强模式敏感域名: $real_ip_domain"
  fi
  if setting_contains skip-proxy "$real_ip_domain"; then
    fail "skip-proxy 仍残留已迁入 always-real-ip 的域名: $real_ip_domain"
  fi
done
if grep -E '^skip-proxy[[:space:]]*=.*(162\.14\.0\.0/16|211\.99\.96\.0/19|162\.159\.19[235]\.0/24)' "$scan_root/Surge.conf" >/dev/null; then
  fail "skip-proxy 仍残留已清理的历史公网 CIDR"
fi
if ! awk '
  BEGIN { in_proxy=0; bad=0 }
  /^[[:space:]]*\[Proxy\][[:space:]]*$/ { in_proxy=1; next }
  /^[[:space:]]*\[/ { in_proxy=0 }
  in_proxy && /^[[:space:]]*[^#;[:space:]][^=]*=/ {
    name = $0
    sub(/=.*/, "", name)
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
    if (name !~ /^(VLESS-[0-9]+|Hysteria|Snell|Node-[0-9]+|Tailnet)$/) bad=1
  }
  END { exit bad }
' "$scan_root/Surge.conf"; then
  fail "Surge.conf 节点名称尚未统一为公开别名"
fi
if ! awk '
  BEGIN { in_group=0; bad=0 }
  /^[[:space:]]*\[Proxy Group\][[:space:]]*$/ { in_group=1; next }
  /^[[:space:]]*\[/ { in_group=0 }
  in_group && /^[[:space:]]*[^#;[:space:]][^=]*=/ && /policy-path[[:space:]]*=/ {
    name = $0
    sub(/=.*/, "", name)
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
    if (name !~ /^(Subscription|Provider)$/ || $0 ~ /\/06jichang\//) bad=1
  }
  END { exit bad }
' "$scan_root/Surge.conf"; then
  fail "Surge.conf 订阅策略组名称或图标尚未脱敏"
fi
for wechat_suffix in '*.qpic.cn' '*.qlogo.cn' '*.weixin.qq.com' '*.wechat.com'; do
  if setting_contains always-real-ip "$wechat_suffix"; then
    fail "Surge.conf always-real-ip 仍残留已移除的微信宽泛后缀"
  fi
done
if grep -q '^ipv6 = true$' "$scan_root/Surge.conf"; then
  grep -q '^ipv6-vif = auto$' "$scan_root/Surge.conf" || fail "启用 IPv6 时共享 General 未使用自动 IPv6 VIF"
elif grep -q '^ipv6 = false$' "$scan_root/Surge.conf"; then
  grep -q '^ipv6-vif = disabled$' "$scan_root/Surge.conf" || fail "禁用 IPv6 时共享 General 未使用 disabled IPv6 VIF"
else
  fail "共享 General IPv6 设置异常"
fi
if grep -Eq '^[[:space:]]*show-error-page-for-reject[[:space:]]*=[[:space:]]*true[[:space:]]*$' "$scan_root/Surge.conf"; then
  fail "共享 General 显式启用了 REJECT 普通 HTTP 错误页"
fi
if grep -h -Eio '[a-z0-9.-]+\.alidns\.com' "${all_public_files[@]}" | grep -Eiv '^dns\.alidns\.com$' >/dev/null; then
  fail "发现未脱敏的个人 AliDNS 地址"
fi
if grep -nE '^[[:space:]]*server-proxy-name[[:space:]]*=' "${config_files[@]}" | grep -v 'server-proxy-name= Hysteria' >/dev/null; then
  fail "发现非占位 Ponte server-proxy-name"
fi
grep -qFx 'hijack-dns = 8.8.8.8:53, 8.8.4.4:53' "$scan_root/Surge.conf" || fail "Surge.conf DNS 劫持项与当前共享配置不一致"
grep -q '^h2 = true$' "$scan_root/Surge.conf" || fail "Surge.conf 缺少 MITM h2 配置"
grep -q '^hostname-disabled = ' "$scan_root/Surge.conf" || fail "Surge.conf 缺少 MITM hostname-disabled 列表"
if grep -Eq '^\[Testing\]|^(download-duration-limit|upload-size-limit|upload-duration-limit)[[:space:]]*=' "$scan_root/Surge.conf"; then
  fail "主配置重新引入已删除的 Mac 测速段"
fi

if awk '
  BEGIN { in_group=0; bad=0 }
  /^\[Proxy Group\][[:space:]]*$/ { in_group=1; next }
  /^\[/ { in_group=0 }
  in_group && /^[[:space:]]*[^#;]/ && /= *(smart|select),/ && /(^|,[[:space:]]*)no-alert=/ { bad=1 }
  END { exit bad ? 0 : 1 }
' "$scan_root/Surge.conf"; then
  fail "Smart/select 策略组仍含无效 no-alert 参数"
fi

required_platform_ad_rules=(
  'RULE-SET,https://ruleset.skk.moe/List/non_ip/reject-drop.conf,REJECT-DROP,pre-matching,extended-matching #!MACOS-ONLY'
  'DOMAIN-SET,https://ruleset.skk.moe/List/domainset/reject.conf,REJECT,pre-matching,extended-matching #!MACOS-ONLY'
  'RULE-SET,https://ruleset.skk.moe/List/non_ip/reject.conf,REJECT,extended-matching'
  'RULE-SET,https://ruleset.skk.moe/List/non_ip/reject-no-drop.conf,REJECT-NO-DROP,extended-matching #!MACOS-ONLY'
)
for required_rule in "${required_platform_ad_rules[@]}"; do
  grep -qFx -- "$required_rule" "$scan_root/Surge.conf" || fail "平台广告规则缺失或条件异常: $required_rule"
done

line_of() {
  awk -v target="$2" '
    /^[[:space:]]*(#|;|\/\/)/ { next }
    index($0, target) > 0 { print NR; exit }
  ' "$1"
}

reject_drop_line="$(line_of "$scan_root/Surge.conf" 'List/non_ip/reject-drop.conf')"
ad_domain_line="$(line_of "$scan_root/Surge.conf" 'List/domainset/reject.conf')"
wechat_line="$(line_of "$scan_root/Surge.conf" 'wechat.list')"
[[ -n "$reject_drop_line" && -n "$ad_domain_line" && "$reject_drop_line" -lt "$ad_domain_line" ]] || fail "广告规则 reject-drop.conf 须置于广告组首位，避免被前置 REJECT 降级"
[[ -n "$ad_domain_line" && -n "$wechat_line" && "$ad_domain_line" -lt "$wechat_line" ]] || fail "微信统一规则未置于广告规则之后"
for ad_rule in 'List/non_ip/reject.conf' 'List/non_ip/reject-no-drop.conf'; do
  ad_line="$(line_of "$scan_root/Surge.conf" "$ad_rule")"
  [[ -n "$ad_line" && "$ad_line" -lt "$wechat_line" ]] || fail "微信统一规则须保留广告优先: $ad_rule"
done
if grep -qE '^DOMAIN,sg(minor)?short\.wechat\.com,' "$scan_root/Surge.conf"; then
  fail "微信端点已并入统一规则集，不应保留独立规则"
fi
ordered_routes=(
  'DOMAIN,metadata.google.internal' 'IP-CIDR,169.254.169.254/32'
  'DOMAIN-SUFFIX,ts.net,Tailnet'
  'List/non_ip/lan.conf'
  'List/domainset/cdn.conf' 'List/non_ip/cdn.conf'
  'List/non_ip/stream.conf' 'List/non_ip/telegram.conf'
  'List/domainset/apple_cdn.conf' 'List/non_ip/microsoft_cdn.conf'
  'DOMAIN,dl.wechat.com,DIRECT,extended-matching'
  'List/domainset/download.conf' 'List/non_ip/download.conf'
  'ai-extra.list' 'List/non_ip/ai.conf' 'List/non_ip/apple_intelligence.conf'
  'DOMAIN,captive.apple.com,DIRECT,extended-matching'
  'List/non_ip/apple_cn.conf' 'List/non_ip/apple_services.conf' 'List/non_ip/microsoft.conf'
  'List/non_ip/global.conf'
  'wechat.list' 'List/non_ip/neteasemusic.conf'
  'List/non_ip/domestic.conf' 'List/non_ip/direct.conf'
  'List/ip/reject.conf' 'List/ip/telegram.conf' 'List/ip/stream.conf' 'List/ip/ai.conf'
  'List/ip/neteasemusic.conf' 'PROCESS-NAME,/Applications/WeChat.app/,'
  'IP-CIDR,100.64.0.0/10,Tailnet,no-resolve'
  'List/ip/lan.conf' 'List/ip/domestic.conf' 'List/ip/china_ip.conf'
  'FINAL,Proxy,dns-failed'
)
previous_route_line=0
for route in "${ordered_routes[@]}"; do
  route_line="$(line_of "$scan_root/Surge.conf" "$route")"
  [[ -n "$route_line" && "$route_line" -gt "$previous_route_line" ]] || fail "规则排序异常: $route"
  previous_route_line="$route_line"
done
wechat_ref_count="$(grep -c 'wechat\.list' "$scan_root/Surge.conf" || true)"
[[ "$wechat_ref_count" -eq 1 ]] || fail "微信统一规则必须仅保留一条远程引用"
if grep -qE 'WeChat_Resolve\.list|blackmatrix7/.*/WeChat' "$scan_root/Surge.conf"; then
  fail "不得直接引用 Blackmatrix7 WeChat 或 WeChat_Resolve 规则"
fi

required_wechat_direct_rules=(
  'DOMAIN-SUFFIX,wechat.com'
  'DOMAIN-SUFFIX,servicewechat.com'
  'DOMAIN-SUFFIX,wxgateway.com'
  'DOMAIN-SUFFIX,wechatlegal.net'
  'DOMAIN-SUFFIX,tenpay.com'
  'DOMAIN-SUFFIX,wechatpay.com'
  'DOMAIN-SUFFIX,wechatpay.cn'
  'DOMAIN-SUFFIX,wecom.work'
  'DOMAIN-SUFFIX,wetype.cn'
  'DOMAIN-SUFFIX,iot-tencent.com'
  'DOMAIN,slife.xy-asia.com'
)
for required_rule in "${required_wechat_direct_rules[@]}"; do
  grep -qFx -- "$required_rule" "$scan_root/wechat.list" || fail "微信统一规则缺少域名: $required_rule"
done
if grep -q '^DOMAIN-SUFFIX,xy-asia\.com$' "$scan_root/wechat.list"; then
  fail "微信域名补充规则仍使用过宽 xy-asia.com 后缀"
fi
if grep -Ev '^[[:space:]]*(#|;|//|$)' "$scan_root/wechat.list" | grep -Eq '(wup\.imtt\.qq\.com|apd-pcdnwxlogin\.teg\.tencent-cloud\.net|soup\.v\.qq\.com|up-hl\.3g\.qq\.com|yun-hl\.3g\.qq\.com|wxs\.qq\.com)'; then
  fail "微信规则含与 Sukka 广告拦截冲突的域名，不应加入微信直连"
fi
if grep -qE 'sg(minor)?short\.wechat\.com' "$scan_root/wechat.list"; then
  fail "微信统一规则仍含过时的海外端点排除或重复精确条目"
fi
if grep -qE '^(IP-CIDR|IP-CIDR6|IP-ASN|DOMAIN-KEYWORD|USER-AGENT|AND),' "$scan_root/wechat.list"; then
  fail "微信统一规则不应使用逻辑规则、静态 IP、ASN、顶层 DOMAIN-KEYWORD 或 USER-AGENT"
fi
wechat_rule_count="$(grep -Ev '^[[:space:]]*(#|;|//|$)' "$scan_root/wechat.list" | wc -l | tr -d ' ')"
[[ "$wechat_rule_count" -eq 11 ]] || fail "微信统一规则数量异常: $wechat_rule_count（预期 11）"
if ! awk '
  /^[[:space:]]*(#|;|\/\/|$)/ { next }
  {
    count++
    if ($0 !~ /^(DOMAIN|DOMAIN-SUFFIX),[a-z0-9.-]+$/) bad=1
    if (seen[$0]++) bad=1
  }
  END { exit (bad || count != 11) }
' "$scan_root/wechat.list"; then
  fail "微信统一规则格式异常、存在重复或条目数量异常"
fi

if [[ -e "$scan_root/quic-reject.list" ]]; then
  fail "已弃用的 quic-reject.list 不应重新加入仓库"
fi

if grep -qE '^[[:space:]]*#!include[[:space:]]' "$scan_root/Surge.conf"; then
  fail "主配置必须独立完整，不能引用分离配置"
fi
grep -qFx 'PROCESS-NAME,/Applications/WeChat.app/,DIRECT,include-children #!MACOS-ONLY' "$scan_root/Surge.conf" ||
  fail "微信应用包兜底缺失或未隔离"
grep -qFx 'DOMAIN-SUFFIX,ts.net,Tailnet' "$scan_root/Surge.conf" ||
  fail "缺少 Tailscale ts.net 域名规则"
grep -qFx 'IP-CIDR,100.64.0.0/10,Tailnet,no-resolve' "$scan_root/Surge.conf" ||
  fail "缺少 Tailscale 100.64.0.0/10 CIDR 规则"
grep -qE '^\*\.local = server:(system|syslib)$' "$scan_root/Surge.conf" ||
  fail "[Host] 缺少 *.local = server:system 或 server:syslib"
if grep -Eq '^[[:space:]]*vif-lockdown[[:space:]]*=' "$scan_root/Surge.conf"; then
  fail "主配置不应保留冗余的 vif-lockdown 项"
fi

if command -v surge-cli >/dev/null 2>&1; then
  surge-cli --check "$scan_root/Surge.conf" >/dev/null
elif [[ -x /Applications/Surge.app/Contents/Applications/surge-cli ]]; then
  /Applications/Surge.app/Contents/Applications/surge-cli --check "$scan_root/Surge.conf" >/dev/null
else
  echo "提示: 当前平台没有 surge-cli，已跳过官方语法检查"
fi

if [[ "$scan_history" == true ]]; then
  git -C "$repo_root" rev-parse --is-inside-work-tree >/dev/null
  while IFS= read -r revision; do
    if git -C "$repo_root" grep -I -E '^[[:space:]]*(ca-p12|ca-passphrase|ca-keystore-name)[[:space:]]*=|^[[:space:]]*\[Keystore\][[:space:]]*$|type[[:space:]]*=[[:space:]]*p12.*base64[[:space:]]*=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含 MITM Keystore 或私钥材料"
    fi
    if git -C "$repo_root" grep -I -E -- '-----BEGIN ([A-Z ]+ )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AKIA[0-9A-Z]{16}' "$revision" 2>/dev/null | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含私钥或平台访问令牌"
    fi
    if git -C "$repo_root" grep -I -E 'psk=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'psk=YOUR_SNELL_PSK' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位 PSK"
    fi
    if git -C "$repo_root" grep -I -E 'password=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'password=YOUR_PROXY_PASSWORD' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位代理密码"
    fi
    if git -C "$repo_root" grep -I -E 'policy-path=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'policy-path=YOUR_SURGE_SUBSCRIPTION_URL' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位订阅地址"
    fi
    if git -C "$repo_root" grep -I -E '^[[:space:]]*secret[[:space:]]*=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'secret = 00000000000000000000000000000000' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位 MTProto secret"
    fi
    if git -C "$repo_root" grep -I -Ei "$private_assignment" "$revision" -- '*.conf' '*.dconf' '*.sgmodule' 2>/dev/null | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含私钥或远程访问凭据"
    fi
    if git -C "$repo_root" grep -I -E 'username[[:space:]]*=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'username=00000000-0000-0000-0000-000000000000' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位 VLESS username"
    fi
    if git -C "$repo_root" grep -I -E 'reality-public-key[[:space:]]*=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'reality-public-key=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位 REALITY 公钥"
    fi
    if git -C "$repo_root" grep -I -E 'reality-short-id[[:space:]]*=' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -v 'reality-short-id=00000000' | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含非占位 REALITY short-id"
    fi
    if git -C "$repo_root" grep -I -E 'exec[[:space:]]*=.*\/Users\/|/Users/' "$revision" -- '*.conf' '*.dconf' 2>/dev/null | grep -q .; then
      fail "Git 历史提交 ${revision:0:12} 含本机用户路径"
    fi
  done < <(git -C "$repo_root" rev-list "$history_ref")
fi

echo "公开配置校验通过"
