<#
.SYNOPSIS
    安装 MuMu 广告屏蔽：把 MuMu 的快捷方式改成“先起守护、再开 MuMu”。

.DESCRIPTION
    改写开始菜单/桌面/任务栏里指向 MuMu 主程序的 .lnk：
      原目标 D:\MuMuPlayer\nx_main\MuMuNxMain.exe
      → D:\APP\MuMu广告屏蔽\MuMuAdGuard.exe --launch "...\MuMuNxMain.exe"
    这样从快捷方式开 MuMu 时，守护自动启动；MuMu 关闭后守护自动退出，
    后台不留任何进程。原快捷方式的参数、工作目录、图标都会保留，
    原始信息备份在 %LOCALAPPDATA%\MuMuAdGuard\shortcut-backup.json。

    本脚本可重复运行；不修改 MuMu 安装目录里的任何文件。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$dir       = $PSScriptRoot
$exe       = Join-Path $dir 'MuMuAdGuard.exe'
$compile   = Join-Path $dir 'build.ps1'
$dataDir   = Join-Path $env:LOCALAPPDATA 'MuMuAdGuard'
$backupFile = Join-Path $dataDir 'shortcut-backup.json'
$startup   = [Environment]::GetFolderPath('Startup')
$oldLnk    = Join-Path $startup 'MuMu广告屏蔽.lnk'
$legacyVbs = Join-Path $dir '启动守护.vbs'
$taskName  = 'MuMuAdGuard'

$muMuExeNames = @('MuMuNxMain.exe', 'MuMuPlayer.exe', 'MuMuMultiPlayer.exe', 'MuMuNxMultiPlayer.exe')

# ---------- 0. 确保 exe 存在 ----------
if (-not (Test-Path $exe) -and (Test-Path $compile)) {
    Write-Host '未找到 MuMuAdGuard.exe，正在编译...'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $compile | Out-Host
}
if (-not (Test-Path $exe)) {
    Write-Host "找不到 $exe，且编译失败。" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }

# ---------- 1. 清理旧方案（常驻守护 / 启动文件夹 / 计划任务） ----------
Get-Process -Name 'MuMuAdGuard' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*' -and $_.CommandLine -like '*屏蔽MuMu广告.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
if (Test-Path $oldLnk) { Remove-Item $oldLnk -Force -ErrorAction SilentlyContinue }
if (Test-Path $legacyVbs) { Remove-Item $legacyVbs -Force -ErrorAction SilentlyContinue }
$ErrorActionPreference = 'Continue'
& schtasks.exe /Delete /TN $taskName /F 2>&1 | Out-Null
$ErrorActionPreference = 'Stop'

# ---------- 2. 找出所有指向 MuMu 主程序的快捷方式 ----------
$sh = New-Object -ComObject WScript.Shell
$searchDirs = @(
    [Environment]::GetFolderPath('StartMenu'),
    [Environment]::GetFolderPath('CommonStartMenu'),
    [Environment]::GetFolderPath('Desktop'),
    [Environment]::GetFolderPath('CommonDesktopDirectory'),
    (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar')
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

$candidates = @()
foreach ($d in $searchDirs) {
    foreach ($f in (Get-ChildItem -Path $d -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
        try { $s = $sh.CreateShortcut($f.FullName) } catch { continue }
        if (-not $s.TargetPath) { continue }      # 坏掉的快捷方式
        $targetName = Split-Path -Leaf $s.TargetPath
        # 指向 MuMu 主程序的，或已经被我们接管的
        if (($muMuExeNames -contains $targetName) -or ($s.TargetPath -ieq $exe)) {
            $candidates += [pscustomobject]@{ Lnk = $s; Path = $f.FullName; Target = $s.TargetPath }
        }
    }
}

if ($candidates.Count -eq 0) {
    Write-Host '没有找到指向 MuMu 主程序的快捷方式（开始菜单/桌面）。' -ForegroundColor Yellow
    Write-Host '请从 MuMu 自己的快捷方式启动一次，或手动指定，然后重新运行本脚本。'
    exit 1
}

# 已有备份（重复运行时不要用被改过的值覆盖原始值）
$backup = @()
if (Test-Path $backupFile) {
    try { $backup = @(Get-Content $backupFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $backup = @() }
}

$patched = 0
$failed = 0
$already = 0
foreach ($c in $candidates) {
    $s = $c.Lnk
    if ($s.TargetPath -ieq $exe) {
        $already++
        Write-Host ('已是接管状态：' + $c.Path)
        continue
    }

    $origTarget = $s.TargetPath
    $origArgs   = $s.Arguments
    $origWd     = $s.WorkingDirectory
    $origIcon   = $s.IconLocation

    $newArgs = '--launch "' + $origTarget + '"'
    if ($origArgs) { $newArgs += ' ' + $origArgs }

    try {
        $s.TargetPath = $exe
        $s.Arguments = $newArgs
        if ($origWd) { $s.WorkingDirectory = $origWd }
        if ($origIcon) { $s.IconLocation = $origIcon }
        $s.Save()
    } catch {
        $failed++
        Write-Host ('接管失败：' + $c.Path) -ForegroundColor Yellow
        Write-Host ('  ' + $_.Exception.Message) -ForegroundColor Yellow
        continue
    }

    # 成功后立刻记一笔备份，避免半途出错后无法还原
    if (-not ($backup | Where-Object { $_.path -ieq $c.Path })) {
        $backup += [pscustomobject]@{
            path        = $c.Path
            target      = $origTarget
            arguments   = $origArgs
            workingDir  = $origWd
            icon        = $origIcon
            description = $s.Description
        }
    }
    if ($backup.Count -gt 0) {
        $json = $backup | ConvertTo-Json -Depth 5
        [IO.File]::WriteAllText($backupFile, $json, (New-Object Text.UTF8Encoding($false)))
    }

    $patched++
    Write-Host ('已接管快捷方式：' + $c.Path) -ForegroundColor Green
}


# 保存备份
if ($backup.Count -gt 0) {
    $json = $backup | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($backupFile, $json, (New-Object Text.UTF8Encoding($false)))
}

Write-Host ''
Write-Host ('完成：本次接管 {0} 个，之前已接管 {1} 个，失败 {2} 个（共找到 {3} 个）。' -f $patched, $already, $failed, $candidates.Count) -ForegroundColor Green
if ($failed -gt 0) {
    Write-Host '有快捷方式写入失败。若位于“所有用户”的开始菜单，请右键以管理员身份运行本脚本。' -ForegroundColor Yellow
}
if ($patched -eq 0 -and $already -eq 0) {
    Write-Host '没有任何快捷方式被接管，安装未生效。' -ForegroundColor Red
    exit 1
}
Write-Host '以后从这些快捷方式开 MuMu，守护会自动跟随启动；MuMu 关闭后守护自动退出，不留后台进程。'
Write-Host ('备份：' + $backupFile)
Write-Host '日志：%LOCALAPPDATA%\MuMuAdGuard\guard.log'
Write-Host '卸载：双击 卸载.cmd（会还原快捷方式）'
Write-Host ''
Write-Host '提示：现在双击开始菜单里的「MuMu模拟器」即可验证，不用重启。' -ForegroundColor Yellow
