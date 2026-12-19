<#
.SYNOPSIS
  W1 一段式抓包：同一段内同时启动 sni_tshark.ps1（主通道）与 mitmdump（辅通道），倒计时后开始，到时长自动停止。
.DESCRIPTION
  用法（三段各跑一次，标签 A/B/C）：
    .\run_segment.ps1 -Tag A -DurationSec 600
    .\run_segment.ps1 -Tag B -DurationSec 600
    .\run_segment.ps1 -Tag C -DurationSec 300
  前提：
    - iPhone 与本机同一 Wi-Fi；手机 Wi-Fi 代理指向本机 IP:8080（辅通道需要；只需域名时可不配代理，主通道仍工作）。
    - 本机防火墙放行 8080（首次启动 mitmdump 时点「允许访问」）。
    - 查询本机局域网 IP：ipconfig（无线局域网适配器的 IPv4 地址）。
  输出：captures\<Tag>\ 下 domains.txt / domains.json / sni.jsonl / mitm.jsonl。
  三段都跑完后：
    python diff_domains.py --a captures\A --b captures\B --c captures\C --out captures\finder_domains.candidate.json
#>
param(
  [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z0-9_]+$')][string]$Tag,
  [int]$DurationSec = 600,
  [string]$Interface = 'Wi-Fi',
  [string]$MitmPort = 8080
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$outDir = Join-Path (Split-Path $root -Parent) ('captures\' + $Tag)
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$mitmdump = Join-Path $root '..\..\tools\mitmproxy_py\bin\mitmdump.exe'
$mitmdump = (Resolve-Path $mitmdump -ErrorAction SilentlyContinue).Path
if (-not $mitmdump) { $mitmdump = 'mitmdump' }
$tsharkArg = @('-Interface', $Interface, '-DurationSec', $DurationSec, '-OutDir', $outDir, '-Tag', $Tag)
$tsharkCand = @('C:\Program Files\Wireshark\tshark.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($tsharkCand) { $tsharkArg += @('-TsharkPath', $tsharkCand) }
Write-Host "[$Tag] 开始 $DurationSec 秒抓包 -> $outDir"
Write-Host "[$Tag] 现在在 iPhone 上开始该段操作（A=纯聊天 / B=只刷视频号 / C=朋友圈+公众号）"
$tsharkJob = Start-Process -FilePath 'powershell' -ArgumentList (@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'sni_tshark.ps1')) + $tsharkArg) -PassThru -WindowStyle Hidden
$mitmJob = $null
if (Test-Path $mitmdump) {
  $env:MITM_W1_OUT = Join-Path $outDir 'mitm.jsonl'
  $mitmJob = Start-Process -FilePath $mitmdump -ArgumentList @('--set','confdir=' + (Join-Path $env:TEMP 'mitmconf'), '-p', $MitmPort, '-s', (Join-Path $PSScriptRoot 'mitm_sniffer.py')) -PassThru -WindowStyle Hidden
  Write-Host "[$Tag] mitmdump 已启动（端口 $MitmPort，输出 mitm.jsonl）"
} else {
  Write-Warning "[$Tag] 未找到 mitmdump，跳过辅通道（主通道 tshark 仍在工作）"
}
$tsharkJob.WaitForExit()
if ($mitmJob -and -not $mitmJob.HasExited) { Stop-Process -Id $mitmJob.Id -Force -ErrorAction SilentlyContinue }
Write-Host "[$Tag] 完成。文件："
Get-ChildItem $outDir | Select-Object Name,Length | Format-Table -AutoSize | Out-String | Write-Host

