<#
.SYNOPSIS
    把 MuMuAdGuard.cs 编译成 MuMuAdGuard.exe（需要 .NET Framework 4.x 自带的 csc）。

.DESCRIPTION
    安装脚本发现 exe 缺失时会自动调用本脚本。
    手动重建：右键 → 使用 PowerShell 运行。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path $csc)) {
    Write-Host '找不到 csc.exe（.NET Framework 4.x 缺失），无法编译。' -ForegroundColor Red
    exit 1
}

$src = Join-Path $PSScriptRoot 'MuMuAdGuard.cs'
$out = Join-Path $PSScriptRoot 'MuMuAdGuard.exe'
if (-not (Test-Path $src)) {
    Write-Host "找不到源码：$src" -ForegroundColor Red
    exit 1
}

$ErrorActionPreference = 'Continue'
& $csc /nologo /target:winexe /optimize+ /platform:anycpu "/out:$out" $src 2>&1 | ForEach-Object {
    if ($_ -match 'error') { Write-Host $_ -ForegroundColor Red }
}
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $out)) {
    Write-Host '编译失败。' -ForegroundColor Red
    exit 1
}

$f = Get-Item $out
Write-Host ('编译完成：{0}（{1:N0} 字节）' -f $f.FullName, $f.Length) -ForegroundColor Green
