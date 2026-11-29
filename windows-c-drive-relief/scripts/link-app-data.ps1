<#
.SYNOPSIS
    把程序的用户数据目录迁到其它盘，并在原位置建立目录联接（junction）。
.DESCRIPTION
    适用于把聊天记录、日志、缓存堆在 AppData 下的程序。流程为：复制到目标盘 -> 校验文件数
    -> 改名原目录做备份 -> 建立联接。任一步失败都会还原，不会留下半成品。
    执行前必须先完全退出目标程序。
.PARAMETER Source
    要迁移的原始目录，例如 "C:\Users\me\AppData\Roaming\Trae CN"。
.PARAMETER TargetRoot
    目标根目录，默认 D:\TraeCache\apps。
.PARAMETER ProcessName
    可选，程序进程名，例如 "Trae CN"。检测到仍在运行会直接终止。
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\link-app-data.ps1 -Source "$env:APPDATA\Trae CN" -ProcessName "Trae CN"
#>
param(
    [Parameter(Mandatory = $true)][string]$Source,
    [string]$TargetRoot = "",
    [string]$ProcessName = ""
)

$ErrorActionPreference = "Stop"

$src = (Resolve-Path $Source).Path.TrimEnd('\')
$leaf = Split-Path $src -Leaf
if (-not $TargetRoot) { $TargetRoot = "D:\TraeCache\apps" }

# 已联接则直接退出，避免二次搬迁
$item = Get-Item $src -Force
if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "该目录已经是联接或符号链接，无需重复迁移：$src"
}

# 程序必须完全退出
if ($ProcessName) {
    $procs = Get-Process -Name $ProcessName -ErrorAction SilentlyContinue
    if ($procs) {
        throw "检测到进程 $ProcessName 仍在运行（PID: $($procs.Id -join ',')），请完全退出后再执行"
    }
}

# 目标盘空间校验
$target = Join-Path $TargetRoot $leaf
$driveLetter = (Split-Path $target -Qualifier).TrimEnd(':')
if (-not (Test-Path "${driveLetter}:\")) { throw "目标盘 ${driveLetter}: 不存在" }
$vol = Get-Volume -DriveLetter $driveLetter
$srcMB = (Get-ChildItem $src -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB
$freeMB = $vol.SizeRemaining / 1MB
Write-Host ("源目录约 {0} MB，目标盘剩余 {1} MB" -f [math]::Round($srcMB, 1), [math]::Round($freeMB, 1))
if ($freeMB -lt ($srcMB * 1.2)) {
    throw "目标盘剩余空间不足（需要约 $([math]::Round($srcMB * 1.2, 0)) MB），已终止"
}

New-Item -ItemType Directory -Path $target -Force | Out-Null

# 第一步：复制，不动原目录
Write-Host "复制 $src -> $target"
robocopy $src $target /E /COPY:DAT /R:2 /W:2 /NFL /NDL /NJH /NJS | Out-Null
$code = $LASTEXITCODE
if ($code -ge 8) {
    throw "复制失败（robocopy 退出码 $code），原目录未做任何改动"
}

# 第二步：校验文件数
$srcCount = (Get-ChildItem $src -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object).Count
$tgtCount = (Get-ChildItem $target -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object).Count
Write-Host "文件数校验：源 $srcCount / 目标 $tgtCount"
if ($tgtCount -lt $srcCount) {
    throw "文件数不一致，已保留原目录，请检查后重试"
}

# 第三步：原目录改名做备份，腾出位置
$stamp = Get-Date -Format "yyyyMMddHHmmss"
$backupName = "$leaf.bak-$stamp"
$backupPath = Join-Path (Split-Path $src -Parent) $backupName
Rename-Item -Path $src -NewName $backupName
Write-Host "原目录已改名为 $backupPath"

# 第四步：建立联接，失败则还原
cmd /c mklink /J "$src" "$target" | Out-Null
if ($LASTEXITCODE -ne 0) {
    Rename-Item -Path $backupPath -NewName $leaf
    throw "创建联接失败，已还原原目录"
}

if (-not (Test-Path $src)) {
    Remove-Item $src -Force -ErrorAction SilentlyContinue
    Rename-Item -Path $backupPath -NewName $leaf
    throw "联接校验失败，已还原原目录"
}

Write-Host "`n完成：$src -> $target"
Write-Host "备份目录：$backupPath"
Write-Host "请启动程序确认聊天记录、设置正常，稳定几天后再手动删除备份目录。"
Write-Host "如需回滚：关闭程序，删除原位置的联接（cmd /c rmdir `"$src`"），再把备份目录改回原名。"
