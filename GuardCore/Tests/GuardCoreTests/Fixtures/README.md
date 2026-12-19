# 测试夹具

| 文件 | 说明 |
|---|---|
| `hello_finder.bin` | TLS 1.3 风格 ClientHello（SNI=finder.video.qq.com），3 字节 record 头 + handshake + 真实字段结构 |
| `hello_wechat.bin` | ClientHello（SNI=channels.weixin.qq.com） |
| `answer.bin` | DNS 应答（A 记录 finder.video.qq.com=101.32.0.1 TTL 120，名字压缩指针 0xC00C） |
| `finder_domains.json` | 与仓库 `config/finder_domains.json` 同源的配置样例 |

说明：夹具是合成样本（结构符合 RFC 8446 / RFC 1035，不是 W1 真机抓包）。
W1 真机校准后，建议把真实 ClientHello 的 TCP payload 用 tshark 导出：
`tshark -r real.pcapng -Y 'tls.handshake.type == 1' -T fields -e tcp.payload | select -first 1` → 去掉冒号写入本目录，
再把对应断言加进 SNIParserTests。
