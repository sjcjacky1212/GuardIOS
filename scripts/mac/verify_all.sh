#!/bin/bash
# GuardIOS — 本地全量校验（Xcode 装好后 / 也可在只有 CLT 的机器上部分运行）
#
# 用法：
#   bash scripts/mac/verify_all.sh                 # 自动探测，能跑的全跑
#   bash scripts/mac/verify_all.sh --with-team TEAMID   # 先写 Team 再生成工程
#
# 步骤：
#   0  环境检查（macOS / arch / xcode-select）
#   1  tools/check_project.py（需要 PyYAML；缺失时尝试用临时目录安装）
#   2  xcodegen generate
#   3  GuardCore 冒烟（不需要 XCTest）
#   4  若 Xcode 可用：xcodebuild -list + 无签名 build + GuardCore swift test
#   5  汇总（记录到 scripts/mac/verify_all.log）
set -uo pipefail

cd "$(dirname "$0")/../.."
REPO_ROOT="$(pwd)"
LOG="$REPO_ROOT/scripts/mac/verify_all.log"
: > "$LOG"
TEAM=""
while [ $# -gt 0 ]; do
  case "$1" in
    --with-team) TEAM="${2:-}"; shift 2 || true ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

say() { echo "$*" | tee -a "$LOG"; }
FAILS=0
run() { # run <描述> <命令...>
  local desc="$1"; shift
  say "—— $desc"
  if "$@" >>"$LOG" 2>&1; then say "✅ $desc"; else say "❌ $desc"; FAILS=$((FAILS+1)); fi
}

say "== GuardIOS 本地全量校验 $(date '+%Y-%m-%d %H:%M:%S') =="
say "PATH=$PATH"
say "git: $(git rev-parse --short HEAD 2>/dev/null || echo n/a) $(git status --porcelain | wc -l | tr -d ' ') 个未提交改动"

say "== [0] 环境 =="
sw_vers | tee -a "$LOG"
uname -m | tee -a "$LOG"
say "xcode-select: $(xcode-select -p 2>/dev/null || echo '未设置')"
XCODE_OK=0
if [ -d /Applications/Xcode.app ] && xcode-select -p 2>/dev/null | grep -q Xcode; then
  XCODE_OK=1
  say "Xcode: $(xcodebuild -version 2>&1 | head -2 | tr '\n' ' ')"
else
  say "Xcode: 不可用（将跳过 xcodebuild 与 swift test）"
fi
say "xcodegen: $(command -v xcodegen >/dev/null && xcodegen --version || echo '未安装')"

say "== [1] project 校验 =="
PYDEPS=""
if ! python3 -c "import yaml" 2>/dev/null; then
  PYDEPS=$(mktemp -d /tmp/guardios_pyyaml.XXXXXX)
  say "PyYAML 缺失，尝试临时安装到 $PYDEPS ..."
  python3 -m pip install --quiet --target "$PYDEPS" pyyaml >>"$LOG" 2>&1 || say "⚠️ PyYAML 安装失败（离线？），跳过 check_project.py"
fi
if [ -n "$PYDEPS" ]; then
  PYTHONPATH="$PYDEPS" python3 tools/check_project.py >>"$LOG" 2>&1
  rc=$?
else
  python3 tools/check_project.py >>"$LOG" 2>&1
  rc=$?
fi
if [ $rc -eq 0 ]; then say "✅ check_project.py 通过"; else say "❌ check_project.py 有 FAIL（详见日志）"; FAILS=$((FAILS+1)); fi
[ -n "$PYDEPS" ] && rm -rf "$PYDEPS"

say "== [2] xcodegen generate =="
if command -v xcodegen >/dev/null; then
  if [ -n "$TEAM" ]; then
    sed -i '' "s/^    DEVELOPMENT_TEAM: .*/    DEVELOPMENT_TEAM: \"$TEAM\"/" project.yml
    say "已写入 DEVELOPMENT_TEAM=$TEAM"
  fi
  run "xcodegen generate" xcodegen generate --spec project.yml
else
  say "⚠️ 无 xcodegen，跳过生成工程"
fi

say "== [2b] Swift 语法解析（swiftc -parse） =="
run "swiftc -parse（App+Monitor+Shield+Tunnel 全部 .swift）" bash -c '/usr/bin/swiftc -parse GuardIOS/App/*.swift GuardIOS/Monitor/*.swift GuardIOS/Shield/*.swift GuardIOS/Tunnel/*.swift'

say "== [2c] 生成工程核对 =="
if [ -f GuardIOS.xcodeproj/project.pbxproj ]; then
  if grep -q "ShieldActionExtension.swift" GuardIOS.xcodeproj/project.pbxproj; then
    say "❌ 生成工程里仍引用了 ShieldActionExtension.swift（应被 excludes）"; FAILS=$((FAILS+1))
  else
    say "✅ ShieldExt 已排除 ShieldActionExtension.swift"
  fi
  if grep -q "com.apple.developer.networking.networkextension" GuardIOS/App/GuardIOS.entitlements 2>/dev/null; then
    say "✅ 主 App entitlements 含 networkextension（packet-tunnel-provider）"
  else
    say "⚠️ 主 App entitlements 未见 networkextension（若尚未生成 entitlements 可忽略）"
  fi
else
  say "⚠️ 未找到 GuardIOS.xcodeproj/project.pbxproj（xcodegen 未运行？）"
fi

say "== [3] GuardCore 冒烟 =="
run "GuardCore 冒烟（Scripts/run_smoke.sh）" bash -c 'cd GuardCore && bash Scripts/run_smoke.sh'

say "== [4] Xcode 路径 =="
if [ "$XCODE_OK" = "1" ]; then
  run "xcodebuild -list" xcodebuild -list -project GuardIOS.xcodeproj
  run "无签名编译" bash -c 'xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug -destination "generic/platform=iOS" -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build'
  run "GuardCore swift test" bash -c 'cd GuardCore && swift test'
else
  say "⚠️ 跳过 xcodebuild -list / 无签名编译 / swift test（需要 Xcode 16.4）"
  say "   装好 Xcode 后运行：bash scripts/mac/xcode_setup_after_install.sh --with-team <TeamID>"
fi

say "== 汇总 =="
if [ "$FAILS" -eq 0 ]; then say "🎉 全部通过（日志：$LOG）"; else say "❌ 共 $FAILS 项失败（日志：$LOG）"; fi
exit $FAILS