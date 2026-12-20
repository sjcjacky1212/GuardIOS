#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
check_project.py — GuardIOS XcodeGen 工程描述校验（Windows 上运行，不调用 xcodegen 本体）

用法:
    python tools/check_project.py                                  # 校验并打印结果（存在 FAIL 时退出码 1）
    python tools/check_project.py --report docs/PROJECT_CHECK.md   # 同时写中文 Markdown 报告

校验分组:
    A  project.yml 语法、targets 集合与 type
    B  sources 路径与 .swift 清单、resources 及 finder_domains.json 结构
    C  GuardCore 本地包、SwiftPM library product、各 target 的 package 依赖、扩展依赖
    D  Bundle ID 唯一/前缀、providerBundleIdentifier 字面量、App Group 一致性、entitlements
    E  Info.plist 生成属性（NSExtension*、NEProviderClasses、UILaunchScreen 等）
    F  CI workflow（YAML、scheme、-project/-scheme、core-tests）
    G  交叉检查（重复类名/符号、未用 import、Info.plist 缺少的常用键等）

脚本只读仓库；不修改 project.yml 或任何 Swift 源码。
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

try:
    import yaml
except ImportError:  # pragma: no cover
    sys.stderr.write("需要 PyYAML：pip install pyyaml\n")
    raise

ROOT = Path(__file__).resolve().parent.parent

# ---------------------------------------------------------------------------
# 期望值（来自任务说明与 docs/API_NOTES.md §0/§4/§5/§6）
# ---------------------------------------------------------------------------
EXPECTED_TARGETS = {
    "GuardIOS": "application",
    "MonitorExt": "app-extension",
    "ShieldExt": "app-extension",
    "TunnelExt": "app-extension",
}
MAIN_BUNDLE_ID = "com.sjcj.guard.GuardIOS"
APP_GROUP = "group.com.sjcj.guard"

EXPECTED_EXTENSION_POINTS = {
    "MonitorExt": "com.apple.deviceactivity.monitor-extension",
    "ShieldExt": "com.apple.ManagedSettingsUI.shield-configuration-service",
    "TunnelExt": "com.apple.networkextension.packet-tunnel",
}
EXPECTED_PRINCIPAL_CLASS = {
    "MonitorExt": "DeviceActivityMonitorExtension",
    "ShieldExt": "ShieldConfigurationExtension",
    "TunnelExt": "PacketTunnelProvider",
}

FAMILY_CONTROLS = "com.apple.developer.family-controls"
APP_GROUPS_KEY = "com.apple.security.application-groups"
NETWORK_EXT_KEY = "com.apple.developer.networking.networkextension"

CORE_PACKAGE = "GuardCore"
CORE_PRODUCT = "GuardCore"
CORE_TEST_TARGET = "GuardCoreTests"
FINDER_KEYS = ("config_version", "channels_domains", "ambiguous_domains", "byte_threshold_per_min")


@dataclass
class Result:
    section: str
    title: str
    status: str  # PASS / FAIL / WARN
    evidence: list = field(default_factory=list)


RESULTS: list = []


def add(section, title, status, evidence):
    ev = evidence if isinstance(evidence, list) else [evidence]
    r = Result(section, title, status, [str(e) for e in ev])
    RESULTS.append(r)
    return r


def rel(p):
    try:
        return str(p.resolve().relative_to(ROOT)).replace("\\", "/")
    except ValueError:
        return str(p)


# ---------------------------------------------------------------------------
# 解析工具
# ---------------------------------------------------------------------------
def load_yaml(path):
    text = path.read_text(encoding="utf-8")
    # 兼容 PyYAML 把 on:/off: 当成布尔键（GitHub Actions 的 `on:` 常见）
    class _Loader(yaml.SafeLoader):
        pass

    # 只让 on:/off: 作为「键」时保持字符串（GitHub Actions 的 `on:`），
    # 值位置（true/false/yes/no）仍按 YAML 1.1 布尔解析（与 xcodegen 的 Yams 一致）。
    def _construct_mapping(loader, node, deep=False):
        loader.flatten_mapping(node)
        mapping = {}
        for key_node, value_node in node.value:
            key = loader.construct_object(key_node, deep=deep)
            if isinstance(key, bool):
                key = "on" if key else "off"
            value = loader.construct_object(value_node, deep=deep)
            mapping[key] = value
        return mapping

    _Loader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping)
    return yaml.load(text, Loader=_Loader)


def norm_list(v):
    if v is None:
        return []
    if isinstance(v, list):
        return v
    return [v]


def src_entries(target):
    out = []
    for s in norm_list(target.get("sources")):
        if isinstance(s, str):
            out.append({"path": s})
        elif isinstance(s, dict) and "path" in s:
            out.append(dict(s))
    return out


def res_entries(target):
    """资源条目：显式 resources 键 + XcodeGen sources 里 buildPhase: resources 的条目。

    XcodeGen 2.49 不认识 target 级 ``resources:`` 键（会 Warning 并忽略），
    因此 project.yml 用 ``sources: - path: X; buildPhase: resources`` 表达资源；
    这里把它也视作资源，避免把资源文件误当成 Swift 源码检查或误报缺失。
    """
    out = []
    for s in norm_list(target.get("resources")):
        if isinstance(s, str):
            out.append({"path": s})
        elif isinstance(s, dict) and "path" in s:
            out.append(dict(s))
    for s in norm_list(target.get("sources")):
        if isinstance(s, dict) and s.get("path") and s.get("buildPhase") == "resources":
            out.append(dict(s))
    return out


def swift_files_under(path):
    return sorted(p for p in path.rglob("*.swift") if p.is_file())


def strip_comments_strings(code):
    """去掉注释与字符串内容（保留换行），用于符号/import 分析。"""
    out = []
    i, n = 0, len(code)
    while i < n:
        c = code[i]
        if c == "/" and i + 1 < n and code[i + 1] == "/":
            j = code.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
            continue
        if c == "/" and i + 1 < n and code[i + 1] == "*":
            depth, j = 1, i + 2
            while j < n and depth > 0:
                if code.startswith("/*", j):
                    depth += 1
                    j += 2
                elif code.startswith("*/", j):
                    depth -= 1
                    j += 2
                else:
                    j += 1
            out.append("".join(ch if ch == "\n" else " " for ch in code[i:j]))
            i = j
            continue
        if c == '"':
            triple = code.startswith('"""', i)
            q = '"""' if triple else '"'
            j = i + len(q)
            while j < n:
                if code[j] == "\\":
                    j += 2
                    continue
                if code.startswith(q, j):
                    j += len(q)
                    break
                j += 1
            out.append('""')
            i = j
            continue
        out.append(c)
        i += 1
    return "".join(out)


IMPORT_RE = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:struct\s+|class\s+|enum\s+|func\s+|var\s+|let\s+|typealias\s+|protocol\s+)?([A-Za-z_][\w.]*)", re.M)
TYPE_DEF_RE = re.compile(r"^\s*(?:(?:public|internal|private|fileprivate|open|final|indirect|nonisolated|@\w+(?:\([^)]*\))?)\s+)*(class|struct|enum|actor|protocol)\s+([A-Za-z_]\w*)", re.M)
CLASS_RE = re.compile(r"^\s*(?:(?:public|internal|private|fileprivate|open|final|indirect)\s+)*class\s+([A-Za-z_]\w*)", re.M)


def analyze_swift(path):
    raw = path.read_text(encoding="utf-8", errors="replace")
    code = strip_comments_strings(raw)
    imports = sorted(set(m.group(1).split(".")[0] for m in IMPORT_RE.finditer(code)))
    types = {}
    for m in TYPE_DEF_RE.finditer(code):
        types.setdefault(m.group(2), m.group(1))
    classes = sorted(set(m.group(1) for m in CLASS_RE.finditer(code)))
    return {
        "raw": raw,
        "code": code,
        "imports": imports,
        "types": types,
        "classes": classes,
        "lines": raw.count("\n") + 1,
    }


def find_literal(code, pattern):
    """在源码（保留字符串）里找 pattern，返回 [(行号, 行文本)]。"""
    out = []
    lines = code.splitlines()
    for m in re.finditer(pattern, code, re.M):
        line = code.count("\n", 0, m.start()) + 1
        txt = lines[line - 1].strip() if line - 1 < len(lines) else ""
        if not out or out[-1][0] != line:
            out.append((line, txt))
    return out


def get_entitlements(target):
    ent = target.get("entitlements") or {}
    return ent.get("properties") or {}


def get_info_properties(target):
    info = target.get("info") or {}
    return info.get("properties") or {}


# ---------------------------------------------------------------------------
# 主校验流程
# ---------------------------------------------------------------------------
def run_checks():
    proj_path = ROOT / "project.yml"
    wf_path = ROOT / ".github" / "workflows" / "ios.yml"
    pkg_path = ROOT / "GuardCore" / "Package.swift"
    config_path = ROOT / "config" / "finder_domains.json"

    # ================= A. YAML / targets =================
    spec = None
    try:
        spec = load_yaml(proj_path)
        add("A", "project.yml YAML 可解析", "PASS",
            "PyYAML SafeLoader 解析成功；顶层键：" + str(list(spec.keys())))
    except Exception as e:  # noqa: BLE001
        add("A", "project.yml YAML 可解析", "FAIL", "解析失败：" + repr(e))

    targets = (spec or {}).get("targets") or {}
    if spec is not None:
        got = set(targets.keys())
        want = set(EXPECTED_TARGETS.keys())
        if got == want:
            add("A", "targets 集合 = {GuardIOS, MonitorExt, ShieldExt, TunnelExt}", "PASS",
                "实际 targets 键：" + str(sorted(got)))
        else:
            add("A", "targets 集合 = {GuardIOS, MonitorExt, ShieldExt, TunnelExt}", "FAIL",
                ["缺少：" + str(sorted(want - got)), "多余：" + str(sorted(got - want))])
        for tname, etype in EXPECTED_TARGETS.items():
            t = targets.get(tname)
            if not isinstance(t, dict):
                add("A", tname + ".type == " + etype, "FAIL", "target " + tname + " 不存在")
                continue
            got_type = t.get("type")
            platform = t.get("platform")
            ok = got_type == etype
            ev = ["type: " + str(got_type) + " (期望 " + etype + ")", "platform: " + str(platform)]
            if got_type == "app-extension" and platform != "iOS":
                ok = False
                ev.append("app-extension 的 platform 应为 iOS")
            add("A", tname + ".type == " + etype, "PASS" if ok else "FAIL", ev)
        name = spec.get("name")
        add("A", "project name 存在", "PASS" if name else "FAIL", "name: " + repr(name))

    # ================= B. sources / resources =================
    swift_index = {}  # tname -> {Path: analysis}
    for tname in EXPECTED_TARGETS:
        t = targets.get(tname, {})
        ents = src_entries(t)
        if not ents:
            add("B", tname + ".sources 路径存在且非空（.swift 清单）", "FAIL", "sources 为空或缺失")
            continue
        ev = []
        files = []
        ok = True
        for e in ents:
            if e.get("buildPhase") == "resources":
                continue  # 资源条目由下方 resources 检查负责
            p = ROOT / e["path"]
            exists = p.is_dir()
            swift = swift_files_under(p) if exists else []
            ev.append("sources 路径 " + e["path"] + " " + ("存在" if exists else "不存在") + "；.swift " + str(len(swift)) + " 个")
            if not exists or not swift:
                ok = False
            if e.get("excludes"):
                ev.append("  excludes: " + str(e["excludes"]))
            excl = set(e.get("excludes") or [])
            if excl:
                swift = [s for s in swift if s.name not in excl and rel(s) not in excl]
            for s in swift:
                files.append(s)
                swift_index.setdefault(tname, {})[s] = analyze_swift(s)
        for s in sorted(files, key=rel):
            ev.append("  - " + rel(s))
        add("B", tname + ".sources 路径存在且非空（.swift 清单）", "PASS" if ok else "FAIL", ev)

    for tname in EXPECTED_TARGETS:
        t = targets.get(tname, {})
        rents = res_entries(t)
        if not rents:
            add("B", tname + ".resources 路径存在", "WARN", "未声明 resources（若该 target 不需要资源可忽略）")
            continue
        for e in rents:
            p = ROOT / e["path"]
            add("B", tname + ".resources 路径存在（" + e["path"] + "）", "PASS" if p.exists() else "FAIL",
                "resources 路径 " + e["path"] + " " + ("存在" if p.exists() else "不存在"))

    # finder_domains.json
    if not config_path.exists():
        add("B", "config/finder_domains.json 合法 JSON 且含 channels_domains 等键", "FAIL", "文件不存在")
    else:
        try:
            cfg = json.loads(config_path.read_text(encoding="utf-8"))
            missing = [k for k in FINDER_KEYS if k not in cfg]
            channels = cfg.get("channels_domains")
            channels_ok = isinstance(channels, list) and len(channels) > 0 and all(isinstance(x, str) and x for x in channels)
            ev = ["合法 JSON；顶层键：" + str(list(cfg.keys())),
                  "channels_domains: " + str(channels) + "（非空: " + str(channels_ok) + "）"]
            if missing:
                ev.append("缺少键：" + str(missing))
            add("B", "config/finder_domains.json 合法 JSON 且含 channels_domains 等键",
                "PASS" if (not missing and channels_ok) else "FAIL", ev)
        except Exception as e:  # noqa: BLE001
            add("B", "config/finder_domains.json 合法 JSON 且含 channels_domains 等键", "FAIL", "JSON 解析失败：" + repr(e))
    main_res = [e["path"] for e in res_entries(targets.get("GuardIOS", {}))]
    if any(Path(x).name == "finder_domains.json" and x.replace("\\", "/") == "config/finder_domains.json" for x in main_res):
        pass
    else:
        add("B", "GuardIOS.resources 引用 config/finder_domains.json", "FAIL", "GuardIOS.resources = " + str(main_res))

    # ================= C. packages / GuardCore =================
    pkgs = (spec or {}).get("packages") or {}
    gc = pkgs.get(CORE_PACKAGE)
    gc_path_str = gc.get("path") if isinstance(gc, dict) else (gc if isinstance(gc, str) else None)
    if gc_path_str:
        gc_path = ROOT / gc_path_str
        has_pkg = (gc_path / "Package.swift").is_file()
        add("C", "packages." + CORE_PACKAGE + " 本地路径存在且含 Package.swift",
            "PASS" if (gc_path.is_dir() and has_pkg) else "FAIL",
            ["path: " + gc_path_str, "目录存在: " + str(gc_path.is_dir()), "Package.swift 存在: " + str(has_pkg)])
    else:
        add("C", "packages." + CORE_PACKAGE + " 本地路径存在且含 Package.swift", "FAIL", "packages." + CORE_PACKAGE + " = " + repr(gc))

    pkg_text = pkg_path.read_text(encoding="utf-8") if pkg_path.exists() else ""
    pkg_code = re.sub(r"//[^\n]*", "", pkg_text)  # 去掉行注释，避免注释里的示例干扰正则
    prod_re = re.compile(r"\.library\s*\(\s*name\s*:\s*\"([^\"]+)\"\s*,\s*targets\s*:\s*\[([^\]]*)\]")
    prods = {m.group(1): [x.strip().strip('"') for x in m.group(2).split(",") if x.strip()] for m in prod_re.finditer(pkg_code)}
    pkg_name_m = re.search(r"Package\s*\(\s*name\s*:\s*\"([^\"]+)\"", pkg_code)
    pkg_name = pkg_name_m.group(1) if pkg_name_m else None
    lib_ok = CORE_PRODUCT in prods
    add("C", "SwiftPM library product " + CORE_PRODUCT + " 存在（文本解析 Package.swift）",
        "PASS" if lib_ok else "FAIL",
        ["package name: " + str(pkg_name), "products: " + str(prods)])

    def has_package_dep(tname):
        deps = norm_list(targets.get(tname, {}).get("dependencies"))
        return any(isinstance(d, dict) and d.get("package") == CORE_PACKAGE and d.get("product") == CORE_PRODUCT for d in deps), deps

    for tname in EXPECTED_TARGETS:
        ok, deps = has_package_dep(tname)
        add("C", tname + " 依赖 package " + CORE_PACKAGE + " / product " + CORE_PRODUCT,
            "PASS" if ok else "FAIL", "dependencies: " + str(deps))

    main_deps = norm_list(targets.get("GuardIOS", {}).get("dependencies"))
    dep_targets = [d.get("target") for d in main_deps if isinstance(d, dict) and d.get("target")]
    ext_ok = all(x in dep_targets for x in ("MonitorExt", "ShieldExt", "TunnelExt"))
    add("C", "GuardIOS 依赖 MonitorExt / ShieldExt / TunnelExt", "PASS" if ext_ok else "FAIL",
        "GuardIOS 的 target 依赖: " + str([d for d in main_deps if isinstance(d, dict) and d.get("target")]))

    for tname in EXPECTED_TARGETS:
        files = list(swift_index.get(tname, {}).keys())
        need = [rel(f) for f in files if "GuardCore" in swift_index[tname][f]["imports"]]
        declared, deps = has_package_dep(tname)
        if need and not declared:
            add("C", tname + " 源码 import GuardCore 但未声明 package 依赖", "FAIL", need)
        else:
            add("C", tname + " 源码 import GuardCore ↔ package 依赖一致", "PASS",
                "import GuardCore 的文件: " + str(need or "无") + "；已声明: " + str(declared))

    # ================= D. Bundle ID / App Group / entitlements =================
    bundle_ids = {}
    for tname in EXPECTED_TARGETS:
        t = targets.get(tname, {})
        bundle_ids[tname] = ((t.get("settings") or {}).get("base") or {}).get("PRODUCT_BUNDLE_IDENTIFIER")
    missing_b = [k for k, v in bundle_ids.items() if not v]
    add("D", "每个 target 显式声明 PRODUCT_BUNDLE_IDENTIFIER", "PASS" if not missing_b else "FAIL",
        [k + ": " + str(v) for k, v in bundle_ids.items()])
    vals = [v for v in bundle_ids.values() if v]
    dup = sorted({v for v in vals if vals.count(v) > 1})
    add("D", "PRODUCT_BUNDLE_IDENTIFIER 两两唯一", "PASS" if not dup else "FAIL",
        "bundle ids: " + str(bundle_ids) + ("；重复：" + str(dup) if dup else ""))
    main_bid = bundle_ids.get("GuardIOS") or MAIN_BUNDLE_ID
    for tname in ("MonitorExt", "ShieldExt", "TunnelExt"):
        b = bundle_ids.get(tname) or ""
        add("D", tname + " bundle id 前缀 == " + main_bid + ".*", "PASS" if b.startswith(main_bid + ".") else "FAIL", b)

    for tname in EXPECTED_TARGETS:
        t = targets.get(tname, {})
        base = (t.get("settings") or {}).get("base") or {}
        ev = []
        ok = True
        for key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
            v = base.get(key)
            if v:
                # 这两个文件由 XcodeGen 根据 info/entitlements.path 生成，仓库里不应存在
                on_disk = (ROOT / v).exists()
                ev.append(key + "=" + v + ("（仓库中已有手写文件！会与生成物冲突）" if on_disk else "（由 XcodeGen 生成，仓库中无此文件属正常）"))
        info_path = (t.get("info") or {}).get("path")
        ent_path = (t.get("entitlements") or {}).get("path")
        if info_path and info_path != base.get("INFOPLIST_FILE"):
            ok = False
            ev.append("info.path 与 INFOPLIST_FILE 不一致: " + str(info_path) + " vs " + str(base.get("INFOPLIST_FILE")))
        if ent_path and ent_path != base.get("CODE_SIGN_ENTITLEMENTS"):
            ok = False
            ev.append("entitlements.path 与 CODE_SIGN_ENTITLEMENTS 不一致: " + str(ent_path) + " vs " + str(base.get("CODE_SIGN_ENTITLEMENTS")))
        ev.append("info.path=" + str(info_path) + "；entitlements.path=" + str(ent_path) + "（由 XcodeGen 生成）")
        add("D", tname + " INFOPLIST_FILE/CODE_SIGN_ENTITLEMENTS 与 info/entitlements.path 一致（生成物路径自洽）",
            "PASS" if ok else "FAIL", ev)

    tc = ROOT / "GuardIOS" / "App" / "TunnelControl.swift"
    tunnel_bid = bundle_ids.get("TunnelExt") or ""
    if tc.exists():
        tcode = tc.read_text(encoding="utf-8")
        m = re.search(r"providerBundleIdentifier\s*=\s*\"([^\"]+)\"", tcode)
        lit = m.group(1) if m else None
        ok = lit is not None and lit == tunnel_bid
        add("D", "TunnelControl.providerBundleIdentifier 字面量 == TunnelExt bundle id", "PASS" if ok else "FAIL",
            ["TunnelControl.swift 字面量: " + repr(lit), "TunnelExt bundle id: " + repr(tunnel_bid)] +
            ["providerBundleIdentifier 其他出现位置:"] +
            ["  L" + str(ln) + ": " + txt for ln, txt in find_literal(tcode, r"providerBundleIdentifier")])
    else:
        add("D", "TunnelControl.providerBundleIdentifier 字面量 == TunnelExt bundle id", "FAIL", "TunnelControl.swift 不存在")

    grp_sources = {
        "project.yml entitlements (GuardIOS/MonitorExt/ShieldExt/TunnelExt)": [
            str(x) for t in EXPECTED_TARGETS for x in (get_entitlements(targets.get(t, {})).get(APP_GROUPS_KEY) or [])],
        "FinderModels/SharedKeys.appGroup": [],
        "Monitor Keys appGroup": [],
        "Tunnel AppGroupKeys appGroup": [],
    }
    grp_re = re.compile(r"appGroup\s*=\s*\"([^\"]+)\"")
    for label, f in [
        ("FinderModels/SharedKeys.appGroup", ROOT / "GuardIOS" / "App" / "FinderModels.swift"),
        ("Monitor Keys appGroup", ROOT / "GuardIOS" / "Monitor" / "DeviceActivityMonitorExtension.swift"),
        ("Tunnel AppGroupKeys appGroup", ROOT / "GuardIOS" / "Tunnel" / "TunnelProvider.swift"),
    ]:
        if f.exists():
            grp_sources[label] = grp_re.findall(f.read_text(encoding="utf-8"))
    all_vals = set()
    for v in grp_sources.values():
        all_vals.update(v)
    add("D", "App Group 字符串 " + APP_GROUP + " 在 entitlements / FinderModels / Monitor / Tunnel 一致",
        "PASS" if all_vals == {APP_GROUP} else "FAIL", [k + ": " + str(v) for k, v in grp_sources.items()])

    def ent_check(tname, need_family, need_netext):
        ent = get_entitlements(targets.get(tname, {}))
        probs = []
        if need_family and ent.get(FAMILY_CONTROLS) is not True:
            probs.append(FAMILY_CONTROLS + " 应为 true，实际 " + repr(ent.get(FAMILY_CONTROLS)))
        if need_netext and ent.get(NETWORK_EXT_KEY) != ["packet-tunnel-provider"]:
            probs.append(NETWORK_EXT_KEY + " 应为 [packet-tunnel-provider]，实际 " + repr(ent.get(NETWORK_EXT_KEY)))
        g = ent.get(APP_GROUPS_KEY)
        if not (isinstance(g, list) and APP_GROUP in g):
            probs.append(APP_GROUPS_KEY + " 应包含 " + APP_GROUP + "，实际 " + repr(g))
        add("D", tname + " entitlements 属性", "PASS" if not probs else "FAIL",
            ["entitlements: " + str(ent)] + (["问题：" + str(probs)] if probs else []))

    ent_check("GuardIOS", True, False)
    ent_check("MonitorExt", True, False)
    ent_check("TunnelExt", False, True)
    ent_check("ShieldExt", False, False)

    for tname in EXPECTED_TARGETS:
        ent = get_entitlements(targets.get(tname, {}))
        has_ne = NETWORK_EXT_KEY in ent
        uses_ne = any("NetworkExtension" in info["imports"] for info in swift_index.get(tname, {}).values())
        if uses_ne and not has_ne:
            add("D", tname + " NetworkExtension 使用 ↔ entitlement 一致", "WARN",
                "源码 import NetworkExtension，但 entitlements 无 " + NETWORK_EXT_KEY + "（如只用 NETunnelProviderManager 类 API 则不需要）")
        elif has_ne and not uses_ne:
            add("D", tname + " NetworkExtension 使用 ↔ entitlement 一致", "WARN", "声明了 " + NETWORK_EXT_KEY + " 但源码未 import NetworkExtension")
        else:
            add("D", tname + " NetworkExtension 使用 ↔ entitlement 一致", "PASS",
                "import NetworkExtension: " + str(uses_ne) + "；有网络扩展 entitlement: " + str(has_ne))

    # ================= E. Info.plist 生成属性 =================
    for tname, point in EXPECTED_EXTENSION_POINTS.items():
        info = get_info_properties(targets.get(tname, {}))
        ne = info.get("NSExtension") or {}
        got_point = ne.get("NSExtensionPointIdentifier")
        add("E", tname + ".info NSExtensionPointIdentifier == " + point, "PASS" if got_point == point else "FAIL",
            "实际: " + repr(got_point))
        got_pc = ne.get("NSExtensionPrincipalClass")
        exp_class = EXPECTED_PRINCIPAL_CLASS[tname]
        exp_pc = "$(PRODUCT_MODULE_NAME)." + exp_class
        hits = []
        for f, info_s in swift_index.get(tname, {}).items():
            for ln, txt in find_literal(info_s["code"], r"\bclass\s+" + re.escape(exp_class) + r"\b"):
                hits.append(rel(f) + ":L" + str(ln) + ": " + txt)
        ok = (got_pc == exp_pc) and bool(hits)
        add("E", tname + " NSExtensionPrincipalClass == " + exp_pc + " 且源码存在 class " + exp_class,
            "PASS" if ok else "FAIL",
            ["实际 NSExtensionPrincipalClass: " + repr(got_pc)] + hits + ([] if ok else ["⚠ 不一致或类不存在"]))

    tinfo = get_info_properties(targets.get("TunnelExt", {}))
    attrs = (tinfo.get("NSExtension") or {}).get("NSExtensionAttributes") or {}
    npc = attrs.get("NEProviderClasses")
    add("E", "TunnelExt NSExtensionAttributes.NEProviderClasses 键存在",
        "PASS" if (isinstance(npc, dict) and npc) else "FAIL", "NEProviderClasses: " + repr(npc))
    if isinstance(npc, dict) and npc:
        wk, wv = "com.apple.networkextension.packet-tunnel", "$(PRODUCT_MODULE_NAME).PacketTunnelProvider"
        add("E", "TunnelExt NEProviderClasses[" + wk + "] == " + wv,
            "PASS" if npc.get(wk) == wv else "FAIL", "实际: " + repr(npc.get(wk)))

    minfo = get_info_properties(targets.get("GuardIOS", {}))
    add("E", "GuardIOS Info.plist 有 UILaunchScreen", "PASS" if "UILaunchScreen" in minfo else "FAIL",
        "UILaunchScreen: " + repr(minfo.get("UILaunchScreen")))
    add("E", "GuardIOS UIRequiresFullScreen 存在", "PASS" if minfo.get("UIRequiresFullScreen", True) else "WARN",
        repr(minfo.get("UIRequiresFullScreen")))
    add("E", "GuardIOS 无 NSExtension 键", "PASS" if "NSExtension" not in minfo else "FAIL",
        "NSExtension in info: " + str("NSExtension" in minfo))
    for tname in ("MonitorExt", "ShieldExt", "TunnelExt"):
        info = get_info_properties(targets.get(tname, {}))
        ok = bool(info.get("CFBundleDisplayName")) and bool(info.get("CFBundleName"))
        add("E", tname + " 有 CFBundleDisplayName/CFBundleName", "PASS" if ok else "WARN",
            repr(info.get("CFBundleDisplayName")) + " / " + repr(info.get("CFBundleName")))

    existing_plists = [rel(p) for p in ROOT.glob("GuardIOS/**/Info.plist")]
    add("E", "Info.plist 由 XcodeGen 生成（无手写冲突文件）", "PASS" if not existing_plists else "WARN",
        ("发现手写 Info.plist：" + str(existing_plists)) if existing_plists else "未找到 GuardIOS/**/Info.plist；全部来自 info.properties")
    existing_ents = [rel(p) for p in ROOT.glob("GuardIOS/**/*.entitlements")]
    add("E", "entitlements 由 XcodeGen 生成（无手写冲突文件）", "PASS" if not existing_ents else "WARN",
        ("手写 entitlements：" + str(existing_ents)) if existing_ents else "未找到 GuardIOS/**/*.entitlements")

    # ================= F. CI workflow =================
    wf = None
    if not wf_path.exists():
        add("F", ".github/workflows/ios.yml 存在", "FAIL", "文件不存在")
    else:
        try:
            wf = load_yaml(wf_path)
            add("F", "ios.yml YAML 合法", "PASS", "jobs: " + str(list((wf.get("jobs") or {}).keys())))
        except Exception as e:  # noqa: BLE001
            add("F", "ios.yml YAML 合法", "FAIL", "解析失败：" + repr(e))
    if wf is not None:
        jobs = wf.get("jobs") or {}
        schemes = set(((spec or {}).get("schemes") or {}).keys())
        add("F", "project.yml schemes 中存在 GuardIOS", "PASS" if "GuardIOS" in schemes else "FAIL",
            "schemes: " + str(sorted(schemes)))
        build_steps = ((jobs.get("build") or {}).get("steps") or [])
        build_run = "\n".join(str(s.get("run") or "") for s in build_steps)
        pm = re.search(r"-project\s+(\S+)", build_run)
        sm = re.search(r"-scheme\s+(\S+)", build_run)
        proj_name = (spec or {}).get("name") or ""
        proj_in_ci = pm.group(1) if pm else None
        scheme_in_ci = sm.group(1) if sm else None
        add("F", "xcodebuild -project 与 project.yml name 一致",
            "PASS" if proj_in_ci == proj_name + ".xcodeproj" else "FAIL",
            "CI -project: " + repr(proj_in_ci) + "；期望 " + proj_name + ".xcodeproj")
        add("F", "xcodebuild -scheme 存在于 project.yml schemes", "PASS" if scheme_in_ci in schemes else "FAIL",
            "CI -scheme: " + repr(scheme_in_ci) + "；schemes: " + str(sorted(schemes)))
        add("F", "xcodebuild -destination generic/platform=iOS 且无签名构建",
            "PASS" if ("generic/platform=iOS" in build_run and "CODE_SIGNING_ALLOWED=NO" in build_run) else "WARN",
            "-destination generic/platform=iOS: " + str("generic/platform=iOS" in build_run) +
            "；CODE_SIGNING_ALLOWED=NO: " + str("CODE_SIGNING_ALLOWED=NO" in build_run))
        ct = jobs.get("core-tests")
        if not ct:
            add("F", "core-tests job 存在", "FAIL", "jobs: " + str(list(jobs.keys())))
        else:
            wd = ((ct.get("defaults") or {}).get("run") or {}).get("working-directory")
            add("F", "core-tests working-directory GuardCore 存在",
                "PASS" if (wd == "GuardCore" and (ROOT / "GuardCore").is_dir()) else "FAIL",
                ["working-directory: " + repr(wd), "GuardCore/ 目录存在: " + str((ROOT / "GuardCore").is_dir())])
            ct_run = "\n".join(str(s.get("run") or "") for s in (ct.get("steps") or []))
            has_test = "swift test" in ct_run
            test_targets = re.findall(r"\.testTarget\s*\(\s*name\s*:\s*\"([^\"]+)\"", pkg_code)
            has_target = CORE_TEST_TARGET in test_targets
            tests_dir = ROOT / "GuardCore" / "Tests" / CORE_TEST_TARGET
            test_files = swift_files_under(tests_dir) if tests_dir.exists() else []
            paths_ok = True
            for m in re.finditer(r"\.testTarget\s*\((.*?)\n\s*\)", pkg_code, re.S):
                pm2 = re.search(r"path\s*:\s*\"([^\"]+)\"", m.group(1))
                if pm2 and not (ROOT / "GuardCore" / pm2.group(1)).is_dir():
                    paths_ok = False
            ok = has_test and has_target and bool(test_files) and paths_ok
            add("F", "core-tests 可运行 swift test（Package.swift 中存在 test target）", "PASS" if ok else "FAIL",
                ["CI 含 swift test: " + str(has_test), "Package.swift testTarget: " + str(test_targets),
                 "Tests/" + CORE_TEST_TARGET + "/ 存在: " + str(tests_dir.exists()) + "；测试 .swift " + str(len(test_files)) + " 个"])
        if "env" in wf and wf.get("env") is None:
            add("F", "workflow 顶层 env 为空值", "WARN",
                "project 的 ios.yml 中 env: 后直接是 jobs: → env 为 null；合法但疑似遗留，可删除该行。")

    # ================= G. 交叉检查 =================
    for tname in EXPECTED_TARGETS:
        seen = {}
        for f, info in swift_index.get(tname, {}).items():
            for name, kind in info["types"].items():
                seen.setdefault((kind, name), []).append(rel(f))
        dups = {k: v for k, v in seen.items() if len(v) > 1}
        add("G", tname + " 内顶层类型名无重复", "PASS" if not dups else "FAIL",
            [str(k) + " → " + str(v) for k, v in dups.items()] or ["顶层类型 " + str(len(seen)) + " 个，未发现重名"])

    for tname in EXPECTED_TARGETS:
        names = {}
        for f in swift_index.get(tname, {}):
            names.setdefault(f.name, []).append(rel(f))
        dups = {k: v for k, v in names.items() if len(v) > 1}
        add("G", tname + " 内 .swift 文件名不重复（同 target 编译时文件级符号易冲突）", "PASS" if not dups else "WARN",
            [str(k) + " → " + str(v) for k, v in dups.items()] or ["文件名均唯一"])

    shield_classes = []
    for f, info in swift_index.get("ShieldExt", {}).items():
        for c in info["classes"]:
            shield_classes.append(rel(f) + " :: class " + c)
    principal = (get_info_properties(targets.get("ShieldExt", {})).get("NSExtension") or {}).get("NSExtensionPrincipalClass", "")
    principal_name = principal.split(".")[-1] if principal else ""
    extra = [s for s in shield_classes if not s.endswith("class " + principal_name)]
    if extra:
        add("G", "ShieldExt 多个类：仅 Info 指定的 principal class 生效；其余类不参与 NSExtension 挂载", "WARN",
            ["ShieldExt 源码中的类："] + shield_classes +
            ["Info 指定 principal class: " + principal_name, "未挂载的类：", *("  - " + x for x in extra),
             "结论：ShieldActionExtension 会作为普通类型编进 target（能编译），但不会被系统当 principal 调用；",
             "  其唯一作用被浪费，且若日后误改 Info 为它会导致 ShieldConfiguration 失效。",
             "  若要启用 ShieldAction 需新建独立 app-extension target（point: com.apple.ManagedSettings.shield-action-service）；",
             "  否则建议在 ShieldExt.sources 中对 ShieldActionExtension.swift 加 excludes，减少无效编译单元。"])
    else:
        add("G", "ShieldExt 仅一个类", "PASS", "principal class: " + principal_name)

    # 规则（2026-12-21 lead 更正）：ShieldExt 不应 import FamilyControls。
    #   ApplicationToken / ActivityCategoryToken / WebDomainToken 属于 ManagedSettings 模块
    #   （developer.apple.com/documentation/managedsettings/applicationtoken），不属于 FamilyControls；
    #   ShieldActionDelegate 在 ManagedSettings。ShieldExt 无 family-controls entitlement，保持 FAIL。
    for tname in ("ShieldExt", "TunnelExt"):
        imports_fc = [rel(f) for f, info in swift_index.get(tname, {}).items() if "FamilyControls" in info["imports"]]
        if imports_fc:
            add("G", tname + " 不应 import FamilyControls（无 family-controls entitlement）", "FAIL", imports_fc)
        else:
            add("G", tname + " 未 import FamilyControls", "PASS", "无文件 import FamilyControls")

    # ShieldActionExtension.swift 保留在仓库里但不编入 ShieldExt（project.yml 的 ShieldExt.sources 用
    # excludes 排除）；它只应 import ManagedSettings/ManagedSettingsUI/UIKit。
    shield_action = ROOT / "GuardIOS" / "Shield" / "ShieldActionExtension.swift"
    if shield_action.exists():
        sa_imports = analyze_swift(shield_action)["imports"]
        sa_excluded = False
        for e in src_entries(targets.get("ShieldExt", {})):
            if e.get("path", "").replace("\\", "/") in ("GuardIOS/Shield", "./GuardIOS/Shield") and \
               "ShieldActionExtension.swift" in (e.get("excludes") or []):
                sa_excluded = True
        ok = ("FamilyControls" not in sa_imports) and sa_excluded
        add("G", "ShieldActionExtension.swift 未 import FamilyControls 且未编入 ShieldExt（excludes）",
            "PASS" if ok else "FAIL",
            ["imports: " + str(sa_imports), "ShieldExt excludes 生效: " + str(sa_excluded),
             "Token 类型属 ManagedSettings；若日后启用 ShieldAction 独立 target，需给该 target family-controls entitlement"])
    for tname in ("GuardIOS", "MonitorExt"):
        imports_fc = [rel(f) for f, info in swift_index.get(tname, {}).items() if "FamilyControls" in info["imports"]]
        ent_ok = get_entitlements(targets.get(tname, {})).get(FAMILY_CONTROLS) is True
        if imports_fc and not ent_ok:
            add("G", tname + " import FamilyControls ↔ family-controls entitlement 一致", "FAIL", imports_fc)
        else:
            add("G", tname + " import FamilyControls ↔ family-controls entitlement 一致", "PASS",
                "import FamilyControls: " + str(imports_fc or "无") + "；entitlement family-controls: " + str(ent_ok))

    minfo = get_info_properties(targets.get("GuardIOS", {}))
    if "NSLocalNetworkUsageDescription" in minfo:
        add("G", "GuardIOS Info.plist 含 NSLocalNetworkUsageDescription", "PASS",
            "值: " + repr(minfo["NSLocalNetworkUsageDescription"]))
    else:
        add("G", "GuardIOS Info.plist 含 NSLocalNetworkUsageDescription", "FAIL",
            "缺少；若代码使用本地网络相关 API 需补该键（说明字符串）")
    net_apis = []
    for f, info in swift_index.get("GuardIOS", {}).items():
        for pat in (r"NSNetService", r"Bonjour", r"_services\._", r"MultipeerConnectivity", r"NWBrowser", r"NWListener", r"NWConnection"):
            if re.search(pat, info["code"]):
                net_apis.append(rel(f) + " 命中 " + pat)
    if net_apis:
        add("G", "主 App 源码用到本地网络 API（需 NSLocalNetworkUsageDescription）", "WARN",
            net_apis + [("Info 中已有 NSLocalNetworkUsageDescription" if "NSLocalNetworkUsageDescription" in minfo else "Info 中没有 NSLocalNetworkUsageDescription")])
    else:
        add("G", "主 App 源码未用到 Bonjour/NWBrowser 等本地网络 API", "PASS",
            "NSLocalNetworkUsageDescription 未被实际需要（现有值是可选说明）")

    for tname in ("MonitorExt", "ShieldExt", "TunnelExt"):
        pc = ((get_info_properties(targets.get(tname, {})).get("NSExtension") or {}).get("NSExtensionPrincipalClass") or "")
        add("G", tname + " principal class 带 $(PRODUCT_MODULE_NAME) 前缀",
            "PASS" if pc.startswith("$(PRODUCT_MODULE_NAME).") else "FAIL", pc)

    for tname in EXPECTED_TARGETS:
        t = targets.get(tname, {})
        others = []
        for e in src_entries(t):
            p = ROOT / e["path"]
            if p.is_dir():
                for f in p.rglob("*"):
                    if f.is_file() and f.suffix.lower() not in (".swift", ".h", ".m", ".mm", ".c", ".cpp", ".metal", ".xib",
                                                               ".storyboard", ".xcassets", ".intentdefinition", ".plist",
                                                               ".entitlements", ".lproj", ".json", ".txt", ".md"):
                        others.append(rel(f))
        if others:
            add("G", tname + ".sources 目录内有未知后缀文件", "WARN",
                others + ["XcodeGen 可能把它们当资源拷贝；如不需要请在 sources 加 excludes 或 buildPhase: none"])
        else:
            add("G", tname + ".sources 目录内文件后缀均为源码/资源类型", "PASS", "")

    for tname in EXPECTED_TARGETS:
        if not swift_index.get(tname):
            add("G", tname + " 至少有一个 .swift 源文件", "FAIL", "没有 .swift")
    app_files = swift_index.get("GuardIOS", {})
    has_main = any("@main" in info["code"] for info in app_files.values())
    has_ui = any("SwiftUI" in info["imports"] or "UIApplicationDelegate" in info["code"] for info in app_files.values())
    add("G", "GuardIOS 有 SwiftUI/UIApplicationDelegate 入口", "PASS" if (has_main or has_ui) else "WARN",
        ["@main: " + str(has_main), "SwiftUI/AppDelegate: " + str(has_ui)] +
        ["  " + rel(f) + " imports " + str(info["imports"]) for f, info in app_files.items() if "@main" in info["code"]])
    for tname in ("MonitorExt", "ShieldExt", "TunnelExt"):
        bad = [rel(f) for f, info in swift_index.get(tname, {}).items() if "@main" in info["code"]]
        add("G", tname + " 不应有 @main（扩展入口由 NSExtension 提供）", "PASS" if not bad else "WARN", bad or "无 @main")

    base_settings = ((spec or {}).get("settings") or {}).get("base") or {}
    for key in ("SWIFT_VERSION", "IPHONEOS_DEPLOYMENT_TARGET", "TARGETED_DEVICE_FAMILY"):
        add("G", "project settings.base 含 " + key, "PASS" if key in base_settings else "WARN", str(base_settings.get(key)))

    if pkg_code:
        for m in re.finditer(r"\.target\s*\(\s*name\s*:\s*\"([^\"]+)\".*?path\s*:\s*\"([^\"]+)\"", pkg_code, re.S):
            nm, pth = m.group(1), m.group(2)
            ok = (ROOT / "GuardCore" / pth).is_dir()
            add("G", "Package.swift target " + nm + " path " + pth + " 存在", "PASS" if ok else "FAIL",
                "GuardCore/" + pth + " 存在: " + str(ok))

    if "GuardCore/Sources/GuardCore 以源文件方式直接加入每个 target" in proj_path.read_text(encoding="utf-8"):
        add("G", "project.yml 头注释与实际 packages 配置矛盾（仅注释，不影响生成）", "WARN",
            "第 4-5 行注释称「GuardCore 以源文件方式直接加入每个 target（不使用本地包依赖）」，与 packages.path 及 package 依赖矛盾；建议改注释。")

    # 结构体/枚举内部重复（粗粒度：同一 target 内同名 struct/enum/protocol 的顶层重复已查；这里查 enum case 重名跨文件常见冲突）
    for tname in ("GuardIOS", "MonitorExt", "TunnelExt"):
        ext_targets = []
        for f, info in swift_index.get(tname, {}).items():
            if re.search(r"\bextension\s+(GuardCore\.)?(GuardConfig|QuotaEngine|PushPayload|DomainMatcher|DNSParser|SNIParser|ConfigStore)\b", info["code"]):
                ext_targets.append(rel(f))
        if ext_targets:
            add("G", tname + " 对 GuardCore 类型的 extension 冲突检查", "WARN",
                ext_targets + ["GuardCore 是 SwiftPM 模块；对 GuardCore 公开类型做 extension 合法但无法访问其 internal 成员，注意不要访问 internal API。"])


def render_report(proj_path, pkg_path, wf_path, config_path):
    counts = {"PASS": 0, "FAIL": 0, "WARN": 0}
    for r in RESULTS:
        counts[r.status] += 1
    spec = load_yaml(proj_path) if proj_path.exists() else {}
    lines = []
    lines.append("# GuardIOS — XcodeGen 工程描述校验报告")
    lines.append("")
    lines.append("- 校验脚本：tools/check_project.py（Windows 上运行；只做文本/结构解析，不调用 xcodegen 本体）")
    lines.append("- 校验对象：project.yml、GuardCore/Package.swift、config/finder_domains.json、.github/workflows/ios.yml、GuardIOS/{App,Monitor,Shield,Tunnel}/*.swift")
    lines.append("- 生成方式：python tools/check_project.py --report docs/PROJECT_CHECK.md")
    lines.append("")
    lines.append("**汇总：PASS " + str(counts["PASS"]) + " / FAIL " + str(counts["FAIL"]) + " / WARN " + str(counts["WARN"]) + "**")
    lines.append("")
    lines.append("| 编号 | 分组 | 检查项 | 结论 |")
    lines.append("|---|---|---|---|")
    for i, r in enumerate(RESULTS, 1):
        lines.append("| " + str(i) + " | " + r.section + " | " + r.title.replace("|", "\\|") + " | **" + r.status + "** |")
    lines.append("")
    fails = [r for r in RESULTS if r.status == "FAIL"]
    warns = [r for r in RESULTS if r.status == "WARN"]
    lines.append("## FAIL 项")
    lines.append("")
    if not fails:
        lines.append("无。")
    for r in fails:
        lines.append("- (" + r.section + ") " + r.title)
        for e in r.evidence:
            lines.append("  - " + e)
    lines.append("")
    lines.append("## WARN 项")
    lines.append("")
    if not warns:
        lines.append("无。")
    for r in warns:
        lines.append("- (" + r.section + ") " + r.title)
        for e in r.evidence:
            lines.append("  - " + e.strip())
    lines.append("")
    lines.append("## 详细证据（逐条）")
    lines.append("")
    for i, r in enumerate(RESULTS, 1):
        lines.append("### " + str(i) + ". [" + r.status + "] (" + r.section + ") " + r.title)
        lines.append("")
        for e in r.evidence:
            for line in e.splitlines():
                s = line.strip()
                lines.append(("    " if s.startswith("- ") else "  - ") + s)
        lines.append("")
    lines.append("## 附录 A：每个 target 的 .swift 清单")
    lines.append("")
    for tname in EXPECTED_TARGETS:
        t = (spec.get("targets") or {}).get(tname, {})
        lines.append("### " + tname)
        for e in src_entries(t):
            p = ROOT / e["path"]
            lines.append("- 路径：" + e["path"])
            for s in swift_files_under(p):
                n = s.read_text(encoding="utf-8", errors="replace").count("\n") + 1
                lines.append("  - " + rel(s) + "（" + str(n) + " 行）")
        lines.append("")
    lines.append("## 附录 B：Info.plist / entitlements 生成属性快照（来自 project.yml）")
    lines.append("")
    for tname in EXPECTED_TARGETS:
        t = (spec.get("targets") or {}).get(tname, {})
        lines.append("### " + tname + "（" + str(t.get("type")) + "）")
        lines.append("")
        lines.append("Info.plist properties（XcodeGen 生成 " + str((t.get("info") or {}).get("path")) + "）：")
        lines.append("```json")
        lines.append(json.dumps(get_info_properties(t), ensure_ascii=False, indent=2))
        lines.append("```")
        lines.append("")
        lines.append("entitlements properties（XcodeGen 生成 " + str((t.get("entitlements") or {}).get("path")) + "）：")
        lines.append("```json")
        lines.append(json.dumps(get_entitlements(t), ensure_ascii=False, indent=2))
        lines.append("```")
        lines.append("")
    return "\n".join(lines) + "\n"


def main(argv=None):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass
    ap = argparse.ArgumentParser(description="GuardIOS XcodeGen project spec checker")
    ap.add_argument("--report", help="同时写入 Markdown 报告（如 docs/PROJECT_CHECK.md）")
    ap.add_argument("--quiet", action="store_true", help="不打印逐条结果")
    args = ap.parse_args(argv)
    run_checks()
    counts = {"PASS": 0, "FAIL": 0, "WARN": 0}
    for r in RESULTS:
        counts[r.status] += 1
        if args.quiet:
            continue
        print("[" + r.status + "] (" + r.section + ") " + r.title)
        for e in r.evidence:
            for line in e.splitlines():
                print(("      " + line).encode("utf-8", "replace").decode("utf-8"))
    print("\nSummary: PASS=" + str(counts["PASS"]) + " FAIL=" + str(counts["FAIL"]) + " WARN=" + str(counts["WARN"]))
    if counts["FAIL"]:
        print("FAIL items:")
        for r in RESULTS:
            if r.status == "FAIL":
                print("  - (" + r.section + ") " + r.title + " :: " + "; ".join(r.evidence))
    if args.report:
        md = render_report(ROOT / "project.yml", ROOT / "GuardCore" / "Package.swift",
                           ROOT / ".github" / "workflows" / "ios.yml", ROOT / "config" / "finder_domains.json")
        out = Path(args.report)
        if not out.is_absolute():
            out = ROOT / out
        out.write_text(md, encoding="utf-8")
        print("Report written: " + str(out))
    return 1 if counts["FAIL"] else 0


if __name__ == "__main__":
    sys.exit(main())
