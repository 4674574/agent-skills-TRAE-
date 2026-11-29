---
name: windows-c-drive-relief
display_name: C 盘瘦身 · 缓存与数据外迁
display_name_en: C Drive Relief · Cache and Data Relocation
description: Move Windows temp files, dev caches and project folders off the C drive to free space. Use when asked to reduce C drive usage, migrate npm or pip caches, relocate TEMP/TMP, or put projects on another disk. Not for non-Windows systems or uninstalling apps.
description_zh: 把 Windows 的临时文件、开发缓存与项目目录从 C 盘迁到其它盘，释放空间。当用户要求清理 C 盘、迁移 npm 或 pip 缓存、修改 TEMP/TMP 位置、把项目放到其它磁盘，或把程序数据目录用联接搬迁时使用。不用于非 Windows 系统或卸载软件。
version: 1.0.0
---

# Windows C 盘空间迁移

把能安全迁移的占用从 C 盘搬到其它盘，同时不破坏软件运行。按顺序执行，每步都要验证后再进入下一步。

## 前置判断

1. 列出磁盘并确认目标盘存在、空间充足：
   ```powershell
   Get-Volume | Where-Object {$_.DriveLetter} | Select-Object DriveLetter, FileSystemLabel, @{n='FreeGB';e={[math]::Round($_.SizeRemaining/1GB,1)}}
   ```
   目标盘剩余空间应大于「计划迁移量 + 20 GB」。
2. 统计现状（不要凭空假设）：
   ```powershell
   "TEMP = $env:TEMP"
   foreach ($p in @("$env:LOCALAPPDATA\npm-cache","$env:USERPROFILE\.cache\pip","$env:LOCALAPPDATA\pnpm")) {
     if (Test-Path $p) { "{0}  {1} MB" -f $p, [math]::Round((Get-ChildItem $p -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum/1MB,1) }
   }
   ```
3. 把迁移方案和预计释放空间告诉用户，得到确认后再动手。删除类操作必须单独确认。

## 迁移步骤（默认目标盘 D:）

1. 建目录：`D:\TraeWork`（项目）、`D:\TraeCache\temp`、`D:\TraeCache\npm`、`D:\TraeCache\pnpm`、`D:\TraeCache\pip`
2. 迁移已有 npm 缓存（robocopy 退出码 1 表示「成功复制」，不是失败）：
   ```powershell
   robocopy "$env:LOCALAPPDATA\npm-cache" "D:\TraeCache\npm" /E /MOVE /NFL /NDL /NJH /NJS
   ```
3. 写用户级环境变量（不要用 setx /M 改系统级）：
   ```powershell
   setx TEMP "D:\TraeCache\temp"
   setx TMP "D:\TraeCache\temp"
   setx NPM_CONFIG_CACHE "D:\TraeCache\npm"
   setx PIP_CACHE_DIR "D:\TraeCache\pip"
   ```
4. 若存在 pnpm：`pnpm config set store-dir "D:\TraeCache\pnpm"`
5. 清理 C 盘旧临时文件，被占用的文件报错属正常，不要强删：
   ```powershell
   Get-ChildItem "$env:LOCALAPPDATA\Temp" -Force -ErrorAction SilentlyContinue |
     Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
   ```
6. 验证（必须全部通过才算完成）：
   ```powershell
   foreach ($n in @("TEMP","TMP","NPM_CONFIG_CACHE","PIP_CACHE_DIR")) {
     "{0} = {1}" -f $n, [Environment]::GetEnvironmentVariable($n,"User")
   }
   npm config get cache
   ```
   预期输出均指向目标盘；`npm config get cache` 返回迁移后的真实路径。
7. 告知用户：环境变量只对新进程生效，需要重启对应软件（如 IDE/终端）后才真正落到新盘。

可选：需要直接跑完整流程时用 `scripts/relocate-caches.ps1 -Drive D`。

## 第 4 模块：把程序数据目录迁到其它盘（junction）

适用场景：AI 工具、编辑器、聊天客户端把记录和日志堆在 `C:\Users\<用户>\AppData` 下，动辄几百 MB 且持续增长，而这类目录不受环境变量控制，只能整体搬迁后建目录联接。

1. 先统计占用，定位真正的大头（不要整个 AppData 搬）：
   ```powershell
   Get-ChildItem "$env:APPDATA\<程序名>" -Directory -Force |
     ForEach-Object { [pscustomobject]@{ 目录=$_.Name; MB=[math]::Round((Get-ChildItem $_.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum/1MB,1) } } |
     Sort-Object MB -Descending
   ```
2. **必须先完全退出目标程序**，包括托盘和后台进程，用 `Get-Process` 确认没有残留。程序运行中迁移会锁文件、损坏聊天记录。
3. 执行迁移脚本：
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\link-app-data.ps1 -Source "$env:APPDATA\Trae CN" -ProcessName "Trae CN"
   ```
   脚本顺序是「复制 → 校验文件数 → 原目录改名备份 → 建联接」，任一步失败都会还原，不会留下半成品。
4. 重新打开程序，确认聊天记录、设置、插件都在，然后再让用户删除备份目录（建议先放几天）。
5. 需要回滚：关闭程序，`cmd /c rmdir "<原路径>"` 删掉联接，再把 `<原路径>.bak-<时间戳>` 改回原名。

注意事项：

- 只对单个程序目录做联接，绝不对整个 `AppData`、`Roaming`、`Local` 做。
- 程序升级一般不影响数据目录的联接，但若升级后数据异常，优先怀疑此处并按第 5 步回滚。
- 迁移和程序运行互斥：无法在程序运行期间完成，必须由用户配合退出。

## 边界与禁止

- 不要移动或删除 `C:\Windows`、`Program Files`、`ProgramData`、用户文档等系统或数据目录。
- 不要改系统级 TEMP/TMP（`setx /M`），会影响所有账户和服务。
- 不迁移已安装的软件本体，除非用户明确要求；那种情况优先重新安装到目标盘，而不是剪切目录。
- 不删除报错无法删除的文件，也不要清空整个 Temp 目录里的子目录所有权。
- 迁移前提醒用户保存正在编辑的内容；删除操作先确认再执行。

## 常见坑

- `setx` 写入注册表但当前进程不生效，验证时要用 `[Environment]::GetEnvironmentVariable(name,"User")` 而非 `$env:`。
- Windows PowerShell 5 不支持三元表达式、`??`、`&&`、`||`，也不支持 `(if ...)` 作为表达式；脚本要写成 `if ($x) { ... } else { ... }`。
- `setx` 的值会被截断为 1024 字符，路径不要拼接过长。
- 迁移 npm 缓存时若有 node 进程占用会部分失败，先关闭相关终端再重试。
- 用户目录含中文或空格时，路径必须加引号。
