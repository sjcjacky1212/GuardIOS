@echo off
call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat" -arch=amd64 -no_logo >nul 2>nul
set SWIFTROOT=C:\Users\sjc\AppData\Local\Programs\Swift
set PATH=%SWIFTROOT%\Toolchains\6.4.3+Asserts\usr\bin;%SWIFTROOT%\Runtimes\6.4.3\usr\bin;%PATH%
set SDKROOT=%SWIFTROOT%\Platforms\6.4.3\Windows.platform\Developer\SDKs\Windows.sdk
set DEVELOPER_DIR=%SWIFTROOT%\Toolchains\6.4.3+Asserts
set TEMP=C:\Users\sjc\DSH20261213\tools\tmp
set TMP=%TEMP%
set SWIFT_WORKSPACE_BUILD=C:\Users\sjc\DSH20261213\tools\tmp\swiftbuild
%*
