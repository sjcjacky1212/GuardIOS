# W1 抓包校准工具（Windows）

| 文件 | 作用 |
|---|---|
| `sni_tshark.ps1` | 主通道：tshark 抓网卡，提取 TCP 443 TLS ClientHello 与 UDP 443 QUIC Initial 的 SNI（不需要装 CA） |
| `mitm_sniffer.py` | 辅通道：mitmproxy addon（`mitmdump -s`），记 CONNECT 主机 + SNI + 解密后请求 URL（需装 mitm.it 证书才有 request 行） |
| `diff_domains.py` | B − A − C 候选域名计算与候选 JSON 草稿 |
| `make_demo_samples.py` | 生成演示用 A/B/C 样本并跑通 `diff_domains.py`（不需要抓包，先自测脚本） |
| `run_segment.ps1` | 一段式抓包：同段同时启动 tshark 主通道 + mitmdump 辅通道，倒计时开始、到时长自动停止，输出到 `captures\<Tag>\`。用法：`.\run_segment.ps1 -Tag A -DurationSec 600`（前提：手机代理指向本机 8080；详见 `docs/W1_CALIBRATION.md`） |

## 快速自测（无需手机）

```powershell
cd C:\Users\sjc\DSH20261213\GuardIOS\tools\w1
python make_demo_samples.py --out demo_out
python diff_domains.py --a demo_out\A --b demo_out\B --c demo_out\C --out demo_out\finder_domains.candidate.json
```

预期：candidate 中出现 `finder.video.qq.com` 与 `channels.weixin.qq.com`（演示样本里的视频号专属域名）。

## 真机抓包（iPhone 配代理）

1. Windows 与 iPhone 同一 Wi-Fi；查询 Windows 局域网 IP（`ipconfig` 看“无线局域网适配器”的 IPv4 地址）。
2. 若用 mitmproxy 辅通道：Windows 放行 8080 端口；手机 Wi-Fi 代理 → 手动 → 服务器=Windows IP、端口 8080。
3. 只需要域名：**不用装 CA**（CONNECT 行 + SNI 就够）。需要看 URL/路径确认用途：手机浏览器访问 `http://mitm.it` 装 CA，再到 设置→通用→关于本机→证书信任设置 打开完全信任。
4. 三段独立抓包（每段先停上一段、隔 ≥30 秒，避免残留连接串段）：
   - A 纯聊天 10 分钟：`sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 600 -OutDir captures\A -Tag A`
   - B 只刷视频号 10 分钟（含点赞/评论/作者主页/直播各一小段）
   - C 朋友圈+公众号 5 分钟（含公众号文章内视频，注意 mpvideo.qpic.cn 属于 ambiguous，默认不计）
   - 同段同时启动 mitmdump 辅通道：`$env:MITM_W1_OUT='captures\A\mitm.jsonl'; mitmdump -p 8080 -s mitm_sniffer.py`（mitmproxy 12 的 `-l/--save-flow` 写的是流文件，不是 JSONL；JSONL 由 addon 自己写）
5. 计算：`python diff_domains.py --a captures\A --b captures\B --c captures\C --out out\candidate.json`
6. 人工复核 → 把定稿写进 `config/finder_domains.json`（config_version 递增）→ 可用作热更新 URL 内容。

细节 SOP 见 `docs/W1_CALIBRATION.md`。
