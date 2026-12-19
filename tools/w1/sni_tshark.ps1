<#
.SYNOPSIS
  W1 主通道：用 tshark 从本机网卡抓取 TLS ClientHello 的 SNI 域名与 QUIC Initial 的 SNI，输出域名集合与包/字节统计。
.DESCRIPTION
  只统计域名不需要装 CA：TLS ClientHello 的 SNI 明文可见（未启用 ECH 时）。
  输出目录内三个文件：
    domains.txt   本次抓到的域名（去重、小写、排序）
    domains.json  {tag, start, end, duration_sec, capture_filter, domains: [{domain, packets, bytes_hello}]}
    sni.jsonl      逐条 SNI 事件（ts, domain, src, dst, src_port, dst_port, bytes）
.EXAMPLE
  .\sni_tshark.ps1 -Interface 'Wi-Fi' -DurationSec 600 -OutDir captures\A -Tag A
  # 需要 tshark（Wireshark 自带）；若 tshark 不在 PATH，用 -TsharkPath 指定或安装 Wireshark。
#>
param(
  [Parameter(Mandatory = $true)][string]$Interface,
  [int]$DurationSec = 600,
  [Parameter(Mandatory = $true)][string]$OutDir,
  [string]$Tag = 'A',
  [string]$TsharkPath = 'tshark',
  [string]$BpfFilter = 'tcp port 443 or udp port 443',
  [string]$PcapFile = ''
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$jsonl = Join-Path $OutDir 'sni.jsonl'
$domFile = Join-Path $OutDir 'domains.txt'
$domJson = Join-Path $OutDir 'domains.json'
$start = Get-Date
$startIso = $start.ToString('yyyy-MM-ddTHH:mm:ssK')
$tshark = $TsharkPath
if (-not (Get-Command $tshark -ErrorAction SilentlyContinue)) {
  $cand = @("$env:ProgramFiles\Wireshark\tshark.exe", 'C:\Program Files\Wireshark\tshark.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
  if ($cand) { $tshark = $cand } else { throw 'tshark not found; install Wireshark or pass -TsharkPath' }
}
# tshark -e 字段：frame.time_epoch frame.len ip.src ip.dst tcp.srcport tcp.dstport udp.srcport udp.dstport tls.handshake.extensions_server_name
# 过滤到 SNI 存在的 TCP 包 + QUIC Initial（含 crypto 的 TLS ClientHello，tshark 同样解出 tls.handshake.extensions_server_name）
$dfilter = 'tls.handshake.extensions_server_name'
$fields = @('frame.time_epoch','frame.len','ip.src','ip.dst','tcp.srcport','tcp.dstport','udp.srcport','udp.dstport','tls.handshake.extensions_server_name')
$argList = @('-n','-T','fields','-E',("separator=`t"),'-E','occurrence=a')
foreach ($f in $fields) { $argList += @('-e', $f) }
if ($PcapFile) {
  $argList += @('-r', $PcapFile, '-Y', $dfilter)
} else {
  $argList += @('-i', $Interface, '-f', $BpfFilter, '-Y', $dfilter, '-a', "duration:$DurationSec")
}
$stderrFile = Join-Path $OutDir 'tshark_stderr.txt'
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $tshark
$quoted = foreach ($a in $argList) { $s = [string]$a; if ($s -match '[\s"]' -or $s -eq '') { '"' + ($s -replace '"', '\"') + '"' } else { $s } }
$psi.Arguments = ($quoted -join ' ')
$psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
$psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
$p = [System.Diagnostics.Process]::Start($psi)
$errTask = $p.StandardError.ReadToEndAsync()
$sw = [System.IO.StreamWriter]::new($jsonl, $false, [System.Text.UTF8Encoding]::new($false))
$stats = @{}   # domain -> @{packets; bytes}
$total = 0
while (($line = $p.StandardOutput.ReadLine()) -ne $null) {
  if (-not $line.Trim()) { continue }
  $c = $line -split "`t"
  $ts = $c[0]; $len = [int64]($c[1]); $src = $c[2]; $dst = $c[3]; $tsp = $c[4]; $tdp = $c[5]; $usp = $c[6]; $udp = $c[7]; $snis = $c[8]
  if (-not $snis) { continue }
  foreach ($s in ($snis -split ',')) {
    $d = $s.Trim().TrimEnd('.').ToLowerInvariant()
    if (-not $d) { continue }
    if (-not $stats.ContainsKey($d)) { $stats[$d] = @{ packets = 0; bytes = [int64]0 } }
    $stats[$d].packets += 1; $stats[$d].bytes += $len
    $rec = [ordered]@{ ts = [double]$ts; domain = $d; src = $src; dst = $dst; src_port = $tsp; dst_port = $tdp; quic = [bool]$udp; bytes = $len }
    $sw.WriteLine(($rec | ConvertTo-Json -Compress))
    $total += 1
  }
}
$sw.Flush(); $sw.Dispose()
$p.WaitForExit()
$stderrText = $errTask.Result
if ($stderrText) { Set-Content -Path $stderrFile -Value $stderrText -Encoding UTF8 }
$end = Get-Date
$doms = $stats.Keys | Sort-Object
Set-Content -Path $domFile -Value $doms -Encoding UTF8
$domObjs = @()
foreach ($d in $doms) { $domObjs += [ordered]@{ domain = $d; packets = $stats[$d].packets; bytes = $stats[$d].bytes } }
$summary = [ordered]@{
  tag = $Tag
  start = $startIso
  end = $end.ToString('yyyy-MM-ddTHH:mm:ssK')
  duration_sec = $DurationSec
  capture_filter = $dfilter
  event_count = $total
  unique_domains = $doms.Count
  domains = $domObjs
}
$summary | ConvertTo-Json -Depth 5 | Set-Content -Path $domJson -Encoding UTF8
Write-Host "[$Tag] SNI events=$total unique domains=$($doms.Count) -> $domFile"
Write-Host "[$Tag] next steps: `$env:MITM_W1_OUT='$OutDir\mitm.jsonl'; mitmdump -p 8080 -s tools\w1\mitm_sniffer.py   (start in parallel for the same segment)"
