#!/bin/bash
# GuardCore 快速逻辑冒烟（不依赖 XCTest；仅 Command Line Tools 即可运行）
# 用法：cd GuardCore && bash Scripts/run_smoke.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --target GuardCore >/dev/null
OBJ_DIR=$(ls -d .build/*/debug/GuardCore.build | head -1)
MOD_DIR=$(ls -d .build/*/debug/Modules | head -1)
TMP_BIN=$(mktemp /tmp/guardios_core_smoke.XXXXXX)

swiftc -I "$MOD_DIR" Scripts/smoke_core_logic.swift "$OBJ_DIR"/*.o -o "$TMP_BIN"
"$TMP_BIN"
RC=$?
rm -f "$TMP_BIN" /tmp/guardios_smoke_cfg_*.json
exit $RC