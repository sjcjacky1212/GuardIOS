#!/bin/bash
# GuardIOS — Xcode 装好后的「一次跑完」脚本（需要人工先装好 Xcode 16.4）
#
# 用法：
#   bash scripts/mac/xcode_setup_after_install.sh                # 无签名编译 + GuardCore 单测
#   bash scripts/mac/xcode_setup_after_install.sh --with-team TEAMID
#                                                               # 额外把 DEVELOPMENT_TEAM 写入 project.yml
#   bash scripts/mac/xcode_setup_after_install.sh --with-team TEAMID --open
#                                                               # 并打开 Xcode
#
# 说明：
#  - 只修改 `~/GuardIOS` 仓库内的文件（project.yml），不改系统文件；
#  - 任何 git push 都不会自动执行；
#  - Xcode 安装本身需要 Apple ID 登录（见 MAC_PREP_REPORT.md §5），无法自动化。
set -euo pipefail

cd "$(dirname "$0")/../.."
REPO_ROOT="$(pwd)"
TEAM=""
DO_OPEN=0
FAIL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --with-team)
      TEAM="${2:-}"; shift 2 || FAIL=1
      [ "$FAIL" = 0 ] || { echo "❌ --with-team 需要一个 10 位 Team ID" >&2; exit 2; }
      [[ "$TEAM" =~ ^[A-Za-z0-9]{10}$ ]] || { echo "❌ Team ID 格式可疑: '$TEAM'（应为 10 位字母数字）" >&2; exit 2; }
      ;;
    --open) DO_OPEN=1; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "未知参数: $1（--help 查看用法）" >&2; exit 2 ;;
  esac
done

fail() { echo "❌ $*" >&2; exit 1; }

echo "== [0/6] 检查 Xcode =="
if [ ! -d "/Applications/Xcode.app" ] && [ ! -d "/Applications/Xcode-beta.app" ]; then
  fail "未找到 /Applications/Xcode.app。请先按 MAC_PREP_REPORT.md §5 安装 Xcode 16.4（需 Apple ID 登录）。"
fi
if ! xcode-select -p 2>/dev/null | grep -q "Xcode"; then
  echo "当前 developer 目录不是 Xcode：$(xcode-select -p 2>/dev/null || true)"
  echo "请执行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  fail "developer 目录未指向 Xcode"
fi
xcodebuild -version || fail "xcodebuild 不可用（可能需要 sudo xcodebuild -license accept / -runFirstLaunch）"
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || fail "iOS SDK 未就绪（可能需要 sudo xcodebuild -runFirstLaunch）"

echo "== [1/6] 检查 XcodeGen =="
command -v xcodegen >/dev/null 2>&1 || fail "缺少 xcodegen。参考 HANDOFF_MAC.md §1：brew install xcodegen 或下载 release 放到 /usr/local/bin。"
xcodegen --version

echo "== [2/6] 生成工程 =="
xcodegen generate --spec project.yml

echo "== [3/6] 列出 scheme/target =="
xcodebuild -list -project GuardIOS.xcodeproj

if [ -n "$TEAM" ]; then
  echo "== [3.5] 写入 DEVELOPMENT_TEAM = $TEAM =="
  if grep -q '^    DEVELOPMENT_TEAM: ""$' project.yml; then
    sed -i '' "s/^    DEVELOPMENT_TEAM: \"\"$/    DEVELOPMENT_TEAM: \"$TEAM\"/" project.yml
  elif grep -q '^    DEVELOPMENT_TEAM:' project.yml; then
    sed -i '' "s/^    DEVELOPMENT_TEAM: .*/    DEVELOPMENT_TEAM: \"$TEAM\"/" project.yml
  else
    echo "⚠️  project.yml 中没有找到 DEVELOPMENT_TEAM 行，请手动在 settings.base 下添加"
  fi
  xcodegen generate --spec project.yml
fi

echo "== [4/6] 无签名编译（与 CI 相同） =="
set -o pipefail
xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee xcodebuild.log | tail -n 30
echo
echo "— 错误行 —"
grep -n -E '(^|: )(error|fatal error):|\*\* BUILD FAILED \*\*' xcodebuild.log || echo 'no error lines'
echo "— 警告（前 30 行）—"
grep -n -E 'warning:' xcodebuild.log | head -n 30 || true

echo "== [5/6] GuardCore 单测（54 tests） =="
(cd GuardCore && swift test 2>&1 | tail -n 20)

if [ "$DO_OPEN" = "1" ]; then
  echo "== [6/6] 打开 Xcode =="
  open GuardIOS.xcodeproj
fi

echo
echo "✅ 完成：$(date '+%Y-%m-%d %H:%M:%S')"
echo "下一步：open GuardIOS.xcodeproj → 4 个 target 选 Team → 连 iPhone Run → 过 HANDOFF_MAC.md §4 的 10 项联调清单。"
echo "（如需把 Team 固化：把 --with-team <TeamID> 重跑一遍即可，脚本会写进 project.yml 并重生成。）"