#!/usr/bin/env python3
# -*- coding: utf-8 -*-"""生成 W1 演示样本（A/B/C）并验证 diff_domains.py 工作。"""
import argparse, json, os, random

COMMON = ["weixin.qq.com", "wx.qlogo.cn", "res.wx.qq.com", "mmbiz.qpic.cn", "mp.weixin.qq.com", "short.weixin.qq.com", "long.weixin.qq.com", "szextshort.weixin.qq.com"]
A_ONLY = ["chat.weixin.qq.com", "exmail.qq.com", "open.weixin.qq.com"]
B_ONLY = ["finder.video.qq.com", "channels.weixin.qq.com", "finder-api.weixin.qq.com", "wxfinder.qq.com"]
C_ONLY = ["mpvideo.qpic.cn", "video.qq.com", "pic.qq.com"]


def write_seg(root, name, base, extra, n):
    d = os.path.join(root, name)
    os.makedirs(d, exist_ok=True)
    doms = base + extra
    data = []
    for i in range(n):
        data.append({"domain": random.choice(doms), "packets": random.randint(1, 30), "bytes": random.randint(1000, 200000)})
    agg = {}
    for e in data:
        a = agg.setdefault(e["domain"], {"domain": e["domain"], "packets": 0, "bytes": 0})
        a["packets"] += e["packets"]; a["bytes"] += e["bytes"]
    js = {"tag": name, "start": "", "end": "", "duration_sec": 600, "capture_filter": "tls.handshake.extensions_server_name", "event_count": n, "unique_domains": len(agg), "domains": list(agg.values())}
    json.dump(js, open(os.path.join(d, "domains.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    open(os.path.join(d, "domains.txt"), "w", encoding="utf-8").write("\n".join(sorted(agg)))
    # mitm.jsonl 示例（混杂 CONNECT/sni/request）
    with open(os.path.join(d, "mitm.jsonl"), "w", encoding="utf-8") as f:
        for e in data[: max(5, n // 3)]:
            f.write(json.dumps({"ts": 1700000000.0, "kind": "connect", "host": e["domain"]}, ensure_ascii=False) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="demo_out")
    ap.add_argument("--seed", type=int, default=7)
    args = ap.parse_args()
    random.seed(args.seed)
    write_seg(args.out, "A", COMMON[:], A_ONLY, 120)
    write_seg(args.out, "B", COMMON[:], B_ONLY, 160)
    write_seg(args.out, "C", COMMON[:], C_ONLY, 80)
    print("demo samples written to", args.out)


if __name__ == "__main__":
    main()
