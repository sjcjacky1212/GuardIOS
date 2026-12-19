$swiftRoot = 'C:\Users\sjc\AppData\Local\Programs\Swift'
$tc = "$swiftRoot\Toolchains\6.4.3+Asserts"
$sdks = "$swiftRoot\Platforms\6.4.3\Windows.platform\Developer\SDKs"
$rt = "$swiftRoot\Runtimes\6.4.3\usr"
$env:Path = "$tc\usr\bin;$rt\bin;$env:Path"
$env:SDKROOT = "$sdks\Windows.sdk"
$env:DEVELOPER_DIR = "$swiftRoot\Toolchains\6.4.3+Asserts"
$env:SWIFT_SDK_STATSDIR = 'C:\Users\sjc\DSH20261213\tools\tmp\sdkstats'
$env:TEMP = 'C:\Users\sjc\DSH20261213\tools\tmp'; $env:TMP = $env:TEMP
$env:CLANG_MODULE_CACHE_PATH = 'C:\Users\sjc\DSH20261213\tools\tmp\clangmod'
