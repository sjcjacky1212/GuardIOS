# 把 GuardIOS 仓库推到 GitHub（在已登录 Git 凭据的终端里运行）
# 用法：.\tools\push_to_github.ps1 -RepoUrl https://github.com/<你的用户名>/GuardIOS.git
param([Parameter(Mandatory=$true)][string]$RepoUrl)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
git remote remove origin 2>$null
git remote add origin $RepoUrl
git push -u origin main
Write-Host 'Pushed. Open the repository Actions tab to watch ios.yml (build + core-tests).'
