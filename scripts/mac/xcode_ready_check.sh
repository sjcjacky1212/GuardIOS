#!/bin/bash
# 一键：Xcode 就绪后的本地无签名编译（与 CI 的 build job 完全同款）
# 用法：bash scripts/mac/xcode_ready_check.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

echo "== 环境 =="
sw_vers
uname -m
xcode-select -p
xcodebuild -version
xcodegen --version

echo "== 1) 生成工程 =="
xcodegen generate --spec project.yml

echo "== 2) 列出 scheme/target（确认生成正常） =="
xcodebuild -list -project GuardIOS.xcodeproj

echo "== 3) 无签名编译（与 CI 一致） =="
set -o pipefail
xcodebuild -project GuardIOS.xcodeproj -scheme GuardIOS -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee xcodebuild.log | tail -n 30
echo
echo "== 4) 错误/警告摘要 =="
grep -n -E '(^|: )(error|fatal error):|\*\* BUILD FAILED \*\*' xcodebuild.log || echo 'no error lines'
grep -n -E 'warning:' xcodebuild.log | head -n 50 || true

echo "== 5) GuardCore 单测 =="
(cd GuardCore && swift test 2>&1 | tail -n 12)
