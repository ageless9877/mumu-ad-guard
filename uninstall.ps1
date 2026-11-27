<#
.SYNOPSIS
    停止并移除 MuMu 广告屏蔽（恢复原状）。

.DESCRIPTION
    1) 结束正在运行的守护进程
    2) 把快捷方式还原成原来的 MuMu 主程序
    3) 清理可能残留的启动文件夹项 / 计划任务 / 旧版 VBS
    不改动 MuMu 模拟器本身。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
$exe       = Join-Path $PSScriptRoot 'MuMuAdGuard.exe'
$dataDir   = Join-Path $env:LOCALAPPDATA 'MuMuAdGuard'
$backupFile = Join-Path $dataDir 'shortcut-backup.json'
$startup   = [Environment]::GetFolderPath('Startup')
$oldLnk    = Join-Path $startup 'MuMu广告屏蔽.lnk'
$legacyVbs = Join-Path $PSScriptRoot '启动守护.vbs'
$taskName  = 'MuMuAdGuard'

# ---------- 1. 结束守护 ----------
Write-Host '正在停止守护进程...'
$found = $false
Get-Process -Name 'MuMuAdGuard' -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        Stop-Process -Id $_.Id -Force -ErrorAction Stop
        Write-Host ('  已结束 MuMuAdGuard.exe（PID {0}）' -f $_.Id)
        $found = $true
    } catch { Write-Host ('  结束 PID {0} 失败：{1}' -f $_.Id, $_.Exception.Message) -ForegroundColor Yellow }
}
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*' -and $_.CommandLine -like '*屏蔽MuMu广告.ps1*' } |
    ForEach-Object {
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Host ('  已结束旧版守护（PID {0}）' -f $_.ProcessId)
        $found = $true
    }
if (-not $found) { Write-Host '  没有正在运行的守护进程' }

# ---------- 2. 还原快捷方式 ----------
Write-Host '正在还原快捷方式...'
if (Test-Path $backupFile) {
    $backup = @()
    try { $backup = @(Get-Content $backupFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $backup = @() }

    if ($backup.Count -eq 0) {
        Write-Host '  备份为空，跳过' -ForegroundColor Yellow
    } else {
        $sh = New-Object -ComObject WScript.Shell
        foreach ($b in $backup) {
            if (-not (Test-Path $b.path)) {
                Write-Host ('  快捷方式已不存在：' + $b.path) -ForegroundColor Yellow
                continue
            }
            $s = $sh.CreateShortcut($b.path)
            if ($s.TargetPath -ine $exe) {
                Write-Host ('  跳过（已被改回）：' + $b.path)
                continue
            }
            $s.TargetPath = $b.target
            $s.Arguments = $b.arguments
            $s.WorkingDirectory = $b.workingDir
            if ($b.icon) { $s.IconLocation = $b.icon }
            if ($b.description) { $s.Description = $b.description }
            $s.Save()
            Write-Host ('  已还原：' + $b.path) -ForegroundColor Green
        }
    }
    Remove-Item $backupFile -Force -ErrorAction SilentlyContinue
} else {
    Write-Host '  没有快捷方式备份（可能没安装过，或备份已删除）'
}

# ---------- 3. 清理旧的自动启动项 ----------
Write-Host '正在清理自动启动项...'
& schtasks.exe /End /TN $taskName 2>&1 | Out-Null
& schtasks.exe /Delete /TN $taskName /F 2>&1 | Out-Null
& schtasks.exe /Query /TN $taskName 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) {
    Write-Host '  计划任务仍在，请手动在任务计划程序里删除 MuMuAdGuard。' -ForegroundColor Yellow
} else {
    Write-Host '  计划任务：已清理'
}

if (Test-Path $oldLnk) {
    Remove-Item $oldLnk -Force -ErrorAction SilentlyContinue
    Write-Host '  启动文件夹快捷方式：已删除'
} else {
    Write-Host '  启动文件夹快捷方式：无'
}

if (Test-Path $legacyVbs) {
    Remove-Item $legacyVbs -Force -ErrorAction SilentlyContinue
    Write-Host '  旧版 VBS 启动器：已删除'
}

Write-Host ''
Write-Host '已恢复原状。下次启动 MuMu 模拟器，右下角广告会重新出现。' -ForegroundColor Green
