# -*- coding: utf-8 -*-
"""W1 辅通道：mitmproxy addon，记录 HTTPS 连接的 CONNECT 主机与 TLS ClientHello 的 SNI（装 CA 后还记录解密请求 URL）。

用法（mitmproxy 12 起 --save-flow/-l 写入的是流文件，addon 自己写 JSONL）：
  $env:MITM_W1_OUT = 'captures\A\mitm.jsonl'
  mitmdump -p 8080 -s tools\w1\mitm_sniffer.py
  # 或在 PowerShell 里一次性设置：
  $env:MITM_W1_OUT='captures\A\mitm.jsonl'; mitmdump -p 8080 -s tools\w1\mitm_sniffer.py
未设置 MITM_W1_OUT 时只 print 到 stdout（不写文件）。
输出：每行一条 JSON：{ts, kind: connect|sni|request, host, sni?, path?, method?}
注意：QUIC/UDP 443 不走 HTTP 代理，主通道 tshark 抓 UDP 443 已覆盖；两通道结果在 diff_domains.py 合并去重。
"""
import json, os, sys, time
from mitmproxy import http, tls

OUT = os.environ.get("MITM_W1_OUT", "")


def _write(rec):
    line = json.dumps(rec, ensure_ascii=False)
    if OUT:
        try:
            d = os.path.dirname(os.path.abspath(OUT))
            if d:
                os.makedirs(d, exist_ok=True)
            with open(OUT, "a", encoding="utf-8") as f:
                f.write(line + "\n")
        except Exception as e:
            print("[W1] write failed:", e, file=sys.stderr, flush=True)
    print("[W1] " + line, flush=True)


def tls_clienthello(data):
    try:
        hello = data.client_hello
        sni = getattr(hello, "sni", None)
        if sni:
            _write({"ts": time.time(), "kind": "sni", "host": sni, "sni": sni})
    except Exception:
        pass


def http_connect(flow):
    try:
        h = flow.request.pretty_host
        _write({"ts": time.time(), "kind": "connect", "host": h})
    except Exception:
        pass


def request(flow):
    try:
        _write({"ts": time.time(), "kind": "request", "method": flow.request.method,
                "host": flow.request.pretty_host, "path": flow.request.path, "url": flow.request.url})
    except Exception:
        pass


addons = [tls_clienthello, http_connect, request]
