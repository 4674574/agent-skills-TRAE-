<#
.SYNOPSIS
    把 Windows 上的临时目录与开发缓存从 C 盘迁移到指定磁盘。
.DESCRIPTION
    创建目标目录、迁移已有的 npm 缓存、写入用户级环境变量，并可选清理 C 盘旧 Temp。
    只修改当前用户的设置，不触碰系统级配置和已安装软件。
.PARAMETER Drive
    目标盘符，例如 D。默认 D。
.PARAMETER Root
    目标缓存根目录。默认 <Drive>:\TraeCache。
.PARAMETER SkipTempCleanup
    跳过清理 C 盘旧 Temp 目录。
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\relocate-caches.ps1 -Drive D
#>
param(
    [string]$Drive = "D",
    [string]$Root = "",
    [switch]$SkipTempCleanup
)

$ErrorActionPreference = "Stop"

$letter = $Drive.TrimEnd(':')
if ($letter -notmatch '^[A-Za-z]$') {
    throw "盘符不合法: $Drive"
}
if (-not (Test-Path "${letter}:\")) {
    throw "目标盘 ${letter}: 不存在"
}
if (-not $Root) {
    $Root = "${letter}:\TraeCache"
}

$vol = Get-Volume -DriveLetter $letter
$freeGB = [math]::Round($vol.SizeRemaining / 1GB, 1)
Write-Host "目标盘 ${letter}: 剩余 $freeGB GB，缓存根目录 $Root"
if ($freeGB -lt 20) {
    throw "目标盘剩余空间不足 20 GB，终止执行"
}

$tempDir = Join-Path $Root "temp"
$npmDir = Join-Path $Root "npm"
$pipDir = Join-Path $Root "pip"
$pnpmDir = Join-Path $Root "pnpm"
foreach ($d in @($Root, $tempDir, $npmDir, $pipDir, $pnpmDir)) {
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    Write-Host "已就绪目录 $d"
}

# 1. 迁移已有 npm 缓存
$oldNpm = Join-Path $env:LOCALAPPDATA "npm-cache"
if ((Test-Path $oldNpm) -and ((Get-ChildItem $oldNpm -Force -ErrorAction SilentlyContinue).Count -gt 0)) {
    Write-Host "迁移 npm 缓存 $oldNpm -> $npmDir"
    robocopy $oldNpm $npmDir /E /MOVE /NFL /NDL /NJH /NJS | Out-Null
    $code = $LASTEXITCODE
    # robocopy: 0 无变化, 1 成功复制, >=2 出错
    if ($code -ge 8) {
        Write-Warning "robocopy 退出码 $code，部分文件可能被占用，请关闭 node 进程后重试"
    } else {
        Write-Host "npm 缓存迁移完成（robocopy 退出码 $code）"
    }
} else {
    Write-Host "无既有 npm 缓存需要迁移"
}

# 2. 写入用户级环境变量
$vars = @{
    TEMP             = $tempDir
    TMP              = $tempDir
    NPM_CONFIG_CACHE = $npmDir
    PIP_CACHE_DIR    = $pipDir
}
foreach ($name in $vars.Keys) {
    setx $name $vars[$name] | Out-Null
    Write-Host ("设置 {0} = {1}" -f $name, $vars[$name])
}

# 3. pnpm store（仅在已安装时）
if (Get-Command pnpm -ErrorAction SilentlyContinue) {
    pnpm config set store-dir $pnpmDir 2>$null | Out-Null
    Write-Host "pnpm store-dir = $pnpmDir"
}

# 4. 清理 C 盘旧 Temp
if (-not $SkipTempCleanup) {
    $oldTemp = Join-Path $env:LOCALAPPDATA "Temp"
    if (Test-Path $oldTemp) {
        $before = $vol.SizeRemaining
        $sizeBefore = (Get-ChildItem $oldTemp -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB
        Get-ChildItem $oldTemp -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host ("旧 Temp 清理前约 {0} MB，占用中的文件已跳过" -f [math]::Round($sizeBefore, 1))
    }
}

# 5. 验证
Write-Host "`n== 验证（用户级，新进程生效）=="
foreach ($name in $vars.Keys) {
    Write-Host ("{0} = {1}" -f $name, [Environment]::GetEnvironmentVariable($name, "User"))
}
if (Get-Command npm -ErrorAction SilentlyContinue) {
    Write-Host ("npm cache = " + (npm config get cache))
}
Write-Host "`n完成。请重启终端或相关软件使设置生效。"
