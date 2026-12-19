# W1 域名校准 SOP（Windows 可直接执行版）

> 目的：确定「视频号」流量对应的域名集合，写入 `config/finder_domains.json`（与 Android 共用格式，见技术路线 §2.3），
> 供 GuardCore `DomainMatcher` / Tunnel 的 SNI+字节统计使用。
> 当前仓库内 `config/finder_domains.json` 是未校准的初始值：`wechat_version: "uncalibrated"`，
> `channels_domains` 仅含 `finder.video.qq.com` 与 `channels.weixin.qq.com`（+ `ambiguous_domains: mpvideo.qpic.cn`）。
> 校准完成后把 `wechat_version` 改成实测微信版本、`calibrated_at` 改成校准日期。

## 0. 前置条件与诚实边界

- Windows：PowerShell 7（`pwsh`）、Python 3.10+、Wireshark 自带的 `tshark`（或独立安装；`sni_tshark.ps1` 会 `Get-Command tshark`，找不到时用 `-TsharkPath` 指定）、mitmproxy（官网安装器，`mitmdump`/`mitmweb` 在 PATH）。
- iPhone：与 Windows **同一 Wi-Fi**；iOS 16+。
- **Windows 机器作为抓包机时**：手机 Wi-Fi 设 HTTP 代理为 `Windows 局域网 IP:8080`，同时 Windows 的 `tshark` 监听同一块网卡 → 得到两套数据：
  - `mitm_sniffer.py`（辅通道）：拿到 HTTPS 的域名（CONNECT 主机 + TLS ClientHello SNI），还能看路径/参数确认用途。
  - `sni_tshark.ps1`（主通道）：Windows 网卡上抓 TLS ClientHello 的 SNI + **按包统计字节数**，覆盖直连/不走代理的连接（例如部分长连接、UDP/QUIC 443 不会走 HTTP 代理，但 QUIC 的 Initial 包里也有明文 SNI，tshark 能解）。
- **只看域名不需要在 iPhone 上装 CA**：mitmproxy 对 HTTPS 的 CONNECT 请求和 TLS ClientHello 的 SNI 本身就明文可见。
- **HTTP 代理抓不全**：QUIC/UDP 443 与部分直连不经 HTTP 代理；所以 Windows 上必须同时开 `sni_tshark.ps1`。想进一步核对某域名的具体路径/用途，再装 CA 用 mitm 解密。
- **AdGuard G0 预验证（可选但推荐，先做）**：用 AdGuard DNS 自定义过滤器先验证「封掉候选域名 = 视频号不可用，但聊天/朋友圈/公众号不受影响」，5 分钟即可，避免白抓 25 分钟。
- 抓包期间开机 25 分钟（A 10 + B 10 + C 5）；每一段用**独立的标签**（`A`/`B`/`C`），前后加 `--start-time`/`--end-time` 或脚本记录的起止时间，保证三段不混。

## 1. W1 工具脚本（位于 `GuardIOS/tools/w1/`，由另一代理编写）

| 脚本 | 用途 | 常用参数示例（在 `GuardIOS` 目录执行） |
|---|---|---|
| `sni_tshark.ps1` | 主通道：调 `tshark` 抓 Windows 网卡上 TLS ClientHello 的 SNI，并统计每域名包数/字节数（供 `diff_domains.py` 和字节阈值校准） | `pwsh tools/w1/sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 600 -OutDir captures/A -Tag A` |
| `mitm_sniffer.py` | 辅通道：mitmproxy 外挂脚本（`mitmdump -s`），记录 CONNECT 主机与 TLS SNI 到 JSONL（不解密也能看到域名；装 CA 后可看 HTTP 细节） | `$env:MITM_W1_OUT='captures\A\mitm.jsonl'; mitmdump -p 8080 -s tools/w1/mitm_sniffer.py`（另开窗口加 `--mode regular --listen-port 8080`） |
| `diff_domains.py` | 把 A/B/C 三段结果合并去重并计算 `B − A − C`（视频号候选域），同时输出各域名的字节/分钟摘要 | `python tools/w1/diff_domains.py --a captures/A --b captures/B --c captures/C --out captures/finder_domains.candidate.json` |
| `README.md` | 脚本参数说明与输出样例 | 直接查看 |

> 参数名以 `tools/w1/README.md` 和脚本 `-Help` 为准；若脚本未实现某参数，用脚本输出目录里的原始文件手工按第 3 节规则计算即可。
> 输出约定（已实现）：每段目录内 `sni_tshark.ps1` 输出 `domains.txt`（每行一个域名）、`domains.json`（`{"tag":..., "domains":[{"domain":...,"packets":n,"bytes":n}]}`）、`sni.jsonl`（逐条 SNI 事件）；`mitm_sniffer.py` 输出 `mitm.jsonl`（每行 {ts,kind,host/sni,path}）。`diff_domains.py` 接收目录（自动读这三种文件）或直接给单文件。

## 2. 人在 iPhone 上操作的部分

### 2.1 同一 Wi-Fi 与 Windows 侧准备
1. 手机连上和 Windows 同一 SSID 的 Wi-Fi；Windows 上 `ipconfig` 查局域网 IPv4（如 `192.168.1.23`），并在 Windows 防火墙放行 8080（首次启动 mitmdump 时点「允许访问」）。
2. 找网卡名：`Get-NetAdapter | Where-Object Status -eq 'Up' | Select Name,InterfaceDescription`（通常是 `Wi-Fi` 或 `以太网`），后续 `-Interface` 用这个 Name。
3. 确保 Windows 没开代理软件/VPN 抢占路由；关掉手机与 Windows 的 VPN。

### 2.2 iPhone Wi-Fi 代理 → Windows
iPhone「设置 → 无线局域网 → 当前 Wi-Fi 右侧 ⓘ → 配置代理 → 手动」：服务器 = `Windows 局域网 IP`，端口 = `8080`，存储。
测试：手机浏览器打开 `http://mitm.it`，能看到 mitmproxy 证书下载页 = 代理通。

### 2.3 （仅需解密时）安装 mitmproxy CA
1. Safari 访问 `http://mitm.it` → 下载 iOS 描述文件；
2. 设置 → 通用 → VPN与设备管理 → 安装描述文件；
3. 设置 → 通用 → 关于本机 → 证书信任设置 → 打开 mitmproxy 的完全信任。
（A/B/C 三段只统计域名的话可以不做；要看路径/参数或确认用途时再做。）

### 2.4 AdGuard G0 预验证（约 5 分钟）
目的：先验证「封掉候选域 → 视频号不可用，其他功能正常」，若失败说明候选域名不全，先抓包再别急着定稿。
步骤（G0：AdGuard DNS 自定义过滤器）：
1. 手机安装 AdGuard（或 AdGuard Pro）App，进入「DNS 保护」→ 自定义 DNS 过滤器 / 用户规则；
2. 添加两条拦截规则（或按 App 当前版本的「自定义筛选器」界面贴入）：
   ```
   ||finder.video.qq.com^
   ||channels.weixin.qq.com^
   ```
3. 打开微信：刷 1 分钟视频号（应**打不开/一直转圈**）；再切到聊天发两条消息、看 1 分钟朋友圈、打开一篇公众号文章（应**正常**）；
4. 判据：视频号失败 + 聊天/朋友圈/公众号正常 → 候选域名有效，继续抓包补全；若视频号仍能播 → 说明还有别的域（例如 CDN 域名 `*.video.qq.com`、`*.qpic.cn` 等，需 B 段抓包补齐）；若聊天/朋友圈/公众号也坏了 → 说明域名过宽或误伤，记录并回到 A/C 段复核。
5. 关闭 AdGuard DNS 保护，退出 AdGuard，再开始正式抓包。

### 2.5 抓包 SOP（三条样本）
| 段 | 内容 | 时长 | 操作要点 |
|---|---|---|---|
| A | 纯聊天（对照组） | 10 分钟 | 只做：私聊/群聊收发文字+图片+语音+表情包；**不碰**视频号入口、朋友圈、公众号、视频通话 |
| B | 只刷视频号 | 10 分钟 | 视频号信息流刷 10 分钟，包含：点赞/评论各一次、进一个作者个人主页、点一次直播（若入口在） |
| C | 负样本 | 5 分钟 | 朋友圈 5 分钟 + 公众号文章（内含视频）+ 打开 `mpvideo.qpic.cn` 类文章视频，确认这些域要排除（写入 `ambiguous_domains`） |

操作细则：
- 每段开始前：清微信后台（上滑杀掉）、重新打开微信，等 5 秒再开始计时；
- 每段开始/结束在 Windows 端记时间：每个脚本可用 `-DurationSec` 自动结束；或手工在 `captures/<段>/notes.txt` 记开始/结束本地时间；
- 三段之间间隔 ≥30 秒，避免长连接串段；
- 每段都同时开 `sni_tshark.ps1` 与 `mitmdump`（两个窗口），同标签 `A`/`B`/`C`；
- 本轮完整跑完 A→B→C 之后，如 B 段的字节统计偏少（< 阈值 200KB/分钟×10），换 Wi-Fi 时段再跑一次 B 作为补充。

## 2.5 一键分段抓包（推荐）

`tools/w1/run_segment.ps1` 把「同段同时开 tshark 主通道 + mitmdump 辅通道」封装成一条命令：

```powershell
cd C:\Users\sjc\DSH20261213\GuardIOS\tools\w1
.\run_segment.ps1 -Tag A -DurationSec 600   # 然后按提示在 iPhone 上操作（纯聊天）
.\run_segment.ps1 -Tag B -DurationSec 600   # 只刷视频号
.\run_segment.ps1 -Tag C -DurationSec 300   # 朋友圈+公众号
```

每段输出到 `captures\<Tag>\`（domains.txt / domains.json / sni.jsonl / mitm.jsonl）。前提：手机 Wi-Fi 代理指向本机 IP:8080（只需域名时可不配，主通道仍工作）；防火墙放行 8080。
## 3. 合并与 `B − A − C` 计算口径

### 3.1 口径
- 域名一律小写、去掉结尾点；每段取**并集**（tshark 与 mitm 合并去重）得到集合 `A`、`B`、`C`；
- **视频号候选 = B − A − C**：即只在「刷视频号」段出现、不在纯聊天段、也不在负样本段的域名（字面量差集，精确域名匹配；不做后缀展开，含 `*.` 的域名先归一化为普通域名再比）；
- 对候选集按「B 段字节数/分钟」降序人工复核：
  - 仍出现明显不相关的域名（系统/统计/推送：`*.apple.com`、`*.icloud.com`、`*.qq.com` 中的登录/推送域名等）→ 剔除；
  - 出现 `mpvideo.qpic.cn` 或类似文章视频域 → 放 `ambiguous_domains`（`{domain, note}`），不计入 `channels_domains`；
  - `finder.video.qq.com`、`channels.weixin.qq.com` 保留在 `channels_domains` 作为已知基线（即使某段出现次数少）；
- 字节阈值：`byte_threshold_per_min` 默认 `204800`（200 KiB/分钟）。若 B 段中候选域名合计字节/分钟明显高于/低于该值，可据实测调整（如 B 段 10 分钟总字节 ≈ 4MB → 400KB/分钟，可上调到 `409600`）；A 段纯聊天应明显低于阈值（若接近，说明阈值偏低或 A 段混入了视频）。

### 3.2 命令示例（PowerShell，在 `GuardIOS` 目录）
```powershell
New-Item -ItemType Directory -Force captures/A,captures/B,captures/C | Out-Null

# --- A 段（10 分钟内，手机只做纯聊天）---
pwsh tools/w1/sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 600 -OutDir captures/A -Tag A &
mitmdump -p 8080 -l captures/A/mitm.jsonl -s tools/w1/mitm_sniffer.py &
# 手机操作 10 分钟；结束后：
Get-Process mitmdump -ErrorAction SilentlyContinue | Stop-Process

# --- B 段（10 分钟内，手机只刷视频号，含评论/个人主页/直播各一段）---
pwsh tools/w1/sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 600 -OutDir captures/B -Tag B &
mitmdump -l captures/B/mitm.log -s tools/w1/mitm_sniffer.py &
# 10 分钟后：
Get-Process mitmdump -ErrorAction SilentlyContinue | Stop-Process

# --- C 段（5 分钟内，朋友圈 + 公众号）---
pwsh tools/w1/sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 300 -OutDir captures/C -Tag C &
mitmdump -l captures/C/mitm.log -s tools/w1/mitm_sniffer.py &
# 5 分钟后：
Get-Process mitmdump -ErrorAction SilentlyContinue | Stop-Process

# --- 差集 ---
python tools/w1/diff_domains.py --a captures/A/domains.json --b captures/B/domains.json --c captures/C/domains.json --out captures/candidates.txt
Get-Content captures/candidates.txt
```

手工兜底（不依赖 `diff_domains.py`）：若三段各有 `domains.txt`（每行一个域名），
```powershell
$a = Get-Content captures/A/domains.txt | ForEach-Object { $_.Trim().ToLower().TrimEnd('.') } | Sort-Object -Unique
$b = Get-Content captures/B/domains.txt | ForEach-Object { $_.Trim().ToLower().TrimEnd('.') } | Sort-Object -Unique
$c = Get-Content captures/C/domains.txt | ForEach-Object { $_.Trim().ToLower().TrimEnd('.') } | Sort-Object -Unique
$b | Where-Object { $_ -notin $a -and $_ -notin $c } | Set-Content captures/candidates.txt
```

### 3.3 人工复核清单
- [ ] 候选域名每个都有明确用途（视频 CDN/CDN 调度/信令/直播）；
- [ ] 不把 `mpvideo.qpic.cn`、`qpic.cn` 等公共图片/文章视频域放进 `channels_domains`（放 `ambiguous_domains` 并写明 note）；
- [ ] 不把 `channels.weixin.qq.com` 这类可能被聊天/公众号共用的域放错位置（B−A−C 已体现：若它在 A 或 C 出现则不在候选集；基线名单仍保留它）；
- [ ] 记录 `wechat_version`（iPhone 微信 → 我 → 设置 → 关于微信）与 `calibrated_at`（`yyyy-MM-dd`）；
- [ ] `config_version` +1（见下）。

## 4. 定稿与热更新

### 4.1 更新 `config/finder_domains.json`
```json
{
  "config_version": 2,
  "calibrated_at": "2026-12-16",
  "wechat_version": "8.0.xx",
  "channels_domains": ["finder.video.qq.com", "channels.weixin.qq.com", "<候选域>..."],
  "ambiguous_domains": [{"domain": "mpvideo.qpic.cn", "note": "公众号视频，默认不计"}],
  "byte_threshold_per_min": 204800
}
```
- 字段（与 Android 共用、GuardCore `GuardConfig` 解码一致）：`config_version`（整数，**每次发布必须严格递增**，热更新只接受 `> 当前版本`）、`calibrated_at`（日期字符串）、`wechat_version`、`channels_domains`（精确域名，小写；`*.` 前缀或 `.` 前缀会被当作后缀规则）、`ambiguous_domains`（`[{domain, note}]`，默认不计，仅 `includeAmbiguous` 时计入）、`byte_threshold_per_min`（>0，默认 204800）。
- 校验规则（`ConfigStore.validate`）：`config_version ≥ 1`、`channels_domains` 非空、`byte_threshold_per_min > 0`、域名只允许 `a-z 0-9 . - _` 且不含空格 `/` `:`。
- 改完在仓库 `GuardIOS` 目录校验：`python -m json.tool config/finder_domains.json > $null; echo OK`（PowerShell）。
- 该文件同时打在 App bundle（`project.yml` 的 `resources`）并供 `GuardCore/Package.swift` 的 `.copy("../../Config/finder_domains.json")` 引用（注意 Package.swift 里是 `Config` 大写，若构建 GuardCore 包报找不到资源，把路径改成 `config` 或统一大小写）；新装用户默认就用新版本。

### 4.2 触发热更新（已安装用户）
1. 把更新后的 `finder_domains.json` 放到一个 **HTTPS 可访问的静态地址**，例如：
   - GitHub 仓库（签名仓库）`main` 分支的 raw URL：`https://raw.githubusercontent.com/<owner>/<repo>/main/config/finder_domains.json`（私有仓库需带 token 的 URL 或改用公开的静态主机）；
   - 或任意静态托管/CDN 的 URL。
   建议把旧版文件留档（`docs/calibration/YYYY-MM-DD/`）便于回滚。
2. 在 App「设置」里把该 URL 填到 **`finder_domains_remote_url`** 配置项（App Group UserDefaults 的键名就是 `finder_domains_remote_url`；未填 = 不热更新，只用内置/上次版本）。
3. 运行链路：**Monitor 扩展 / 主 App** 负责定期下载该 URL → `ConfigStore.apply(json:)` 校验通过且 `config_version` 大于当前版本才落盘 → 把最新 JSON 写入 App Group 的 **`finder_domains_json`** 键 → **Tunnel 扩展每 10 秒读取一次 App Group 的 `finder_domains_json`**，重建 `DomainMatcher` 生效。
4. 验证：改完 `config_version` 后在 App 里触发一次刷新（或等主 App 下次进入前台），确认新版本生效：重启 VPN 隧道或用调试页看当前 `config_version`；旧版本会被拒绝（`rejectedOlder`），坏 JSON/校验失败会被拒绝（`rejectedInvalid`）并保留旧版（`ConfigStore` 有 `previous` 备份，可回滚）。
5. 回滚：把 `config_version` 降回无效——不能直接降，需发布一个**版本号更大**、内容为旧清单的 JSON；或代码里调用 `ConfigStore.rollback()`。

### 4.3 微信大版本更新后
- 微信大版本（如 8.x → 8.y）可能新增/更换视频号域名：重跑本 SOP 的 A/B/C 三段（可只跑 B 与 C，A 段沿用），对比 `diff_domains.py` 输出，必要时 `config_version` +1 重新发布。

## 5. 产物与完成判据
- `captures/A|B|C/{domains.json,domains.txt,mitm.log}` 三段原始结果与时间记录；
- `captures/candidates.txt`（B−A−C 候选）与人工复核后的最终域名清单（含每条理由）；
- 更新后的 `config/finder_domains.json`（`wechat_version` 非 `uncalibrated`、`calibrated_at` 为校准日期、`config_version` 递增）；
- 记录 G0 预验证结果（视频号封、聊天/朋友圈/公众号正常）。
