#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W1 域名 diff：B − A − C 候选视频号域名（技术路线 §2.3）。

输入可以是任意组合（可多次给 --a/--b/--c）：
  - tshark 输出目录（含 domains.txt / domains.json）
  - mitm_sniffer.py 输出目录（含 mitm.jsonl）
  - 或直接给 .txt 域名清单 / .jsonl

示例：
  python diff_domains.py --a captures/A --b captures/B --c captures/C --out out/finder_domains.candidate.json

口径：域名统一小写、去尾点；A/B/C 各自取并集；候选 = B − (A ∪ C)；输出按 B 段热包里每次出现次数降序。
"""
import argparse, json, os, sys, collections


def norm(d):
    return (d or "").strip().strip('"').lower().rstrip(".")


def load_domain_stats(path):
    """返回 (set(domains), Counter(domain->count))"""
    c = collections.Counter()
    if os.path.isdir(path):
        dt = os.path.join(path, "domains.txt")
        dj = os.path.join(path, "domains.json")
        mj = os.path.join(path, "mitm.jsonl")
        if os.path.isfile(dj):
            try:
                j = json.load(open(dj, encoding="utf-8-sig"))
                for e in j.get("domains", []):
                    d = norm(e.get("domain"))
                    if d:
                        c[d] += int(e.get("packets", 1))
            except Exception as e:
                print("warn:", dj, e, file=sys.stderr)
        if os.path.isfile(dt):
            for line in open(dt, encoding="utf-8-sig"):
                d = norm(line)
                if d and d not in c:
                    c[d] += 1
        if os.path.isfile(mj):
            for line in open(mj, encoding="utf-8-sig"):
                line = line.strip()
                if not line:
                    continue
                try:
                    r = json.loads(line)
                except Exception:
                    continue
                d = norm(r.get("sni") or r.get("host"))
                if d:
                    c[d] += 1
        return set(c), c
    if os.path.isfile(path):
        for line in open(path, encoding="utf-8-sig"):
            line = line.strip()
            if not line:
                continue
            if line.startswith("{"):
                try:
                    r = json.loads(line)
                    d = norm(r.get("sni") or r.get("host") or r.get("domain"))
                    if d:
                        c[d] += 1
                except Exception:
                    pass
            else:
                d = norm(line)
                if d:
                    c[d] += 1
        return set(c), c
    raise SystemExit(f"path not found: {path}")


def merge(paths):
    all_set = set()
    total = collections.Counter()
    for p in paths:
        s, c = load_domain_stats(p)
        all_set |= s
        total.update(c)
    return all_set, total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--a", action="append", default=[], help="样本 A（纯聊天）文件或目录，可多次")
    ap.add_argument("--b", action="append", default=[], help="样本 B（视频号）文件或目录，可多次")
    ap.add_argument("--c", action="append", default=[], help="样本 C（负样本）文件或目录，可多次")
    ap.add_argument("--out", default="", help="输出候选 JSON 路径")
    ap.add_argument("--threshold", type=int, default=204800, help="byte_threshold_per_min 默认值")
    args = ap.parse_args()
    if not args.b:
        raise SystemExit("需要至少一个 --b")
    A, cA = merge(args.a)
    B, cB = merge(args.b)
    C, cC = merge(args.c)
    cand = sorted(B - A - C, key=lambda d: (-cB[d], d))
    print(f"A={len(A)} B={len(B)} C={len(C)}  candidate(B-A-C)={len(cand)}")
    for d in cand:
        print(f"  {d}  b_hits={cB[d]} a_hits={cA.get(d,0)} c_hits={cC.get(d,0)}")
    print("\n-- B 中但在 A 或 C 里出现的（被排除，供复核）--")
    for d in sorted(B & (A | C), key=lambda x: (-cB[x], x))[:50]:
        print(f"  {d}  b_hits={cB[d]} a_hits={cA.get(d,0)} c_hits={cC.get(d,0)}")
    out = {
        "config_version": 1,
        "calibrated_at": "",
        "wechat_version": "",
        "channels_domains": cand,
        "ambiguous_domains": [],
        "byte_threshold_per_min": args.threshold,
        "_note": "自动生成草稿：请人工复核用途，把误杀域名移入 ambiguous_domains 或删除后再定稿",
    }
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        json.dump(out, open(args.out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
        print("wrote", args.out)


if __name__ == "__main__":
    main()
