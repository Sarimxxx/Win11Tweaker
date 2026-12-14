#requires -Version 5.1
# =====================================================================
#  Win11 Tweaker — очистка диска
#  Danger = необратимо (подтверждение в GUI, по умолчанию не отмечено)
#  Не чистим НИКОГДА: Prefetch (ускоряет запуск), журналы событий (диагностика),
#  шейдер-кэши (статтеры в играх) — только отдельным пунктом с предупреждением.
# =====================================================================

function Test-TwPlainFolder([string]$Dir) {
    if ($Dir -notmatch '^[a-z]:\\.+' -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return $false }
    $entry = Get-Item -LiteralPath $Dir -Force -ErrorAction Stop
    while ($entry) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        $entry = $entry.Parent
    }
    return $true
}

function Get-TwFilesSafe([string]$Dir, [string[]]$Exclude = @()) {
    # обход без захода в junction/symlink — чтобы не удалить файлы «по ссылке»
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Dir)
    while ($stack.Count) {
        $d = $stack.Pop()
        try { $entries = (New-Object IO.DirectoryInfo $d).GetFileSystemInfos() } catch { continue }
        foreach ($e in $entries) {
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($Exclude -contains $e.FullName) { continue }
            if ($e -is [IO.DirectoryInfo]) { $stack.Push($e.FullName) } else { $e }
        }
    }
}

function Get-TwDirsSafe([string]$Dir, [string[]]$Exclude = @()) {
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Dir)
    while ($stack.Count) {
        $d = $stack.Pop()
        try { $subs = (New-Object IO.DirectoryInfo $d).GetDirectories() } catch { continue }
        foreach ($s in $subs) {
            if ($s.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($Exclude -contains $s.FullName) { continue }
            $s; $stack.Push($s.FullName)
        }
    }
}

function Remove-TwFiles([string]$Path, [int]$MinAgeHours = 0, [string[]]$Exclude = @()) {
    if (-not (Test-TwPlainFolder $Path)) { return [int64]0 }
    $cut = (Get-Date).AddHours(-$MinAgeHours)
    $freed = [int64]0
    foreach ($f in (Get-TwFilesSafe $Path $Exclude)) {
        if ($MinAgeHours -gt 0 -and $f.LastWriteTime -ge $cut) { continue }
        $len = $f.Length
        try {
            if ($f.Attributes -band [IO.FileAttributes]::ReadOnly) { continue }
            $f.Delete(); $freed += $len
        } catch { Write-TwLog $_.Exception.Message 'WARN' }
    }
    $dirs = @(Get-TwDirsSafe $Path $Exclude) | Sort-Object { $_.FullName.Length } -Descending
    foreach ($d in $dirs) {
        if ($MinAgeHours -gt 0 -and $d.LastWriteTime -ge $cut) { continue }
        try { [IO.Directory]::Delete($d.FullName, $false) } catch [IO.IOException] { continue } catch { Write-TwLog $_.Exception.Message 'WARN' }
    }
    return $freed
}

function Get-TwRecycleBytes {
    $sum = [int64]0
    try { foreach ($i in (New-Object -ComObject Shell.Application).NameSpace(10).Items()) { $sum += [int64]$i.ExtendedProperty('Size') } } catch {}
    return $sum
}

function Get-TwChromeCacheDirs {
    $ud = "$env:LOCALAPPDATA\Google\Chrome\User Data"
    if (-not (Test-Path -LiteralPath $ud)) { return @() }
    Get-ChildItem -LiteralPath $ud -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } | ForEach-Object {
        foreach ($c in 'Cache', 'Code Cache', 'GPUCache') { $p = Join-Path $_.FullName $c; if (Test-Path -LiteralPath $p) { $p } }
    }
}

$script:TwTempExclude = @($script:TwRoot, $script:TwDataRoot)

$script:TwCleanup = @(
    @{ Id = 'temp'; Rec = $true; Name = (Get-TwText 'clean.temp.name')
       Desc = (Get-TwText 'clean.temp.desc')
       Available = { Test-TwPlainFolder $env:TEMP }
       Size = { Get-TwDirBytes $env:TEMP $script:TwTempExclude 1 }
       Run  = { Remove-TwFiles $env:TEMP 24 $script:TwTempExclude } }

    @{ Id = 'wintemp'; Rec = $true; Name = (Get-TwText 'clean.wintemp.name')
       Desc = (Get-TwText 'clean.wintemp.desc')
       Size = { Get-TwDirBytes "$env:SystemRoot\Temp" @() 1 }
       Run  = { Remove-TwFiles "$env:SystemRoot\Temp" 24 } }

    @{ Id = 'do'; Rec = $true; Name = (Get-TwText 'clean.do.name')
       Desc = (Get-TwText 'clean.do.desc')
       Available = { [bool](Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) }
       Size = { try { [int64](Get-DeliveryOptimizationPerfSnap -ErrorAction Stop).CacheSizeBytes } catch { [int64]0 } }
       Run  = { $b = try { [int64](Get-DeliveryOptimizationPerfSnap -ErrorAction Stop).CacheSizeBytes } catch { [int64]0 }; Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue; $b } }

    @{ Id = 'dumps'; Rec = $true; Name = (Get-TwText 'clean.dumps.name')
       Desc = (Get-TwText 'clean.dumps.desc')
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\CrashDumps") + (Get-TwDirBytes "$env:SystemRoot\Minidump") + (Get-TwDirBytes "$env:SystemRoot\LiveKernelReports") +
                $(if (Test-Path "$env:SystemRoot\MEMORY.DMP") { (Get-Item "$env:SystemRoot\MEMORY.DMP" -Force).Length } else { 0 }) }
       Run  = {
           $f = (Remove-TwFiles "$env:LOCALAPPDATA\CrashDumps") + (Remove-TwFiles "$env:SystemRoot\Minidump") + (Remove-TwFiles "$env:SystemRoot\LiveKernelReports")
           if (Test-Path "$env:SystemRoot\MEMORY.DMP") { $len = (Get-Item "$env:SystemRoot\MEMORY.DMP" -Force).Length; Remove-Item "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue; if (-not (Test-Path "$env:SystemRoot\MEMORY.DMP")) { $f += $len } }
           $f } }

    @{ Id = 'wer'; Rec = $true; Name = (Get-TwText 'clean.wer.name')
       Desc = (Get-TwText 'clean.wer.desc')
       Size = { (Get-TwDirBytes "$env:ProgramData\Microsoft\Windows\WER") + (Get-TwDirBytes "$env:LOCALAPPDATA\Microsoft\Windows\WER") }
       Run  = { (Remove-TwFiles "$env:ProgramData\Microsoft\Windows\WER") + (Remove-TwFiles "$env:LOCALAPPDATA\Microsoft\Windows\WER") } }

    @{ Id = 'chrome'; Rec = $true; Name = (Get-TwText 'clean.chrome.name')
       Desc = (Get-TwText 'clean.chrome.desc')
       Available = { @(Get-TwChromeCacheDirs).Count -gt 0 }
       Size = { $s = [int64]0; foreach ($p in Get-TwChromeCacheDirs) { $s += Get-TwDirBytes $p }; $s }
       Run  = {
           if (Get-Process chrome -ErrorAction SilentlyContinue) { Write-TwLog ((Get-TwText 'clean.busy') -f 'Chrome') 'WARN'; return [int64]0 }
           $f = [int64]0; foreach ($p in Get-TwChromeCacheDirs) { $f += Remove-TwFiles $p }; $f } }

    @{ Id = 'ubisoft'; Rec = $true; Name = (Get-TwText 'clean.ubisoft.name')
       Desc = (Get-TwText 'clean.ubisoft.desc')
       Available = { Test-TwPlainFolder "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" }
       Size = { Get-TwDirBytes "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" }
       Run  = {
           if (Get-Process upc, UbisoftConnect -ErrorAction SilentlyContinue) { Write-TwLog ((Get-TwText 'clean.busy') -f 'Ubisoft Connect') 'WARN'; return [int64]0 }
           Remove-TwFiles "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" } }

    @{ Id = 'nvapp'; Rec = $true; Name = (Get-TwText 'clean.nvapp.name')
       Desc = (Get-TwText 'clean.nvapp.desc')
       Available = { Test-TwPlainFolder "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" }
       Size = { Get-TwDirBytes "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" }
       Run  = { Remove-TwFiles "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" } }

    @{ Id = 'dism'; Rec = $true; Name = (Get-TwText 'clean.dism.name')
       Desc = (Get-TwText 'clean.dism.desc')
       Size = { [int64]-1 }
       Run  = {
           $before = Get-TwFreeSpace
           $null = & dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart 2>&1
           Write-TwLog ((Get-TwText 'clean.dismcode') -f $LASTEXITCODE) $(if ($LASTEXITCODE -eq 0) { 'OK' } else { 'WARN' })
           [math]::Max([int64]0, (Get-TwFreeSpace) - $before) } }

    @{ Id = 'npm'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.npm.name')
       Desc = (Get-TwText 'clean.npm.desc')
       Available = { (Test-TwPlainFolder "$env:LOCALAPPDATA\npm-cache\_cacache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\npm-cache\_logs") }
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\npm-cache\_cacache") + (Get-TwDirBytes "$env:LOCALAPPDATA\npm-cache\_logs") }
       Run  = { (Remove-TwFiles "$env:LOCALAPPDATA\npm-cache\_cacache") + (Remove-TwFiles "$env:LOCALAPPDATA\npm-cache\_logs") } }

    @{ Id = 'recycle'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.recycle.name')
       Desc = (Get-TwText 'clean.recycle.desc')
       Size = { Get-TwRecycleBytes }
       Run  = { $b = Get-TwRecycleBytes; Clear-RecycleBin -Force -ErrorAction SilentlyContinue; $b } }

    @{ Id = 'winold'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.winold.name')
       Desc = (Get-TwText 'clean.winold.desc')
       Available = { Test-TwPlainFolder "$env:SystemDrive\Windows.old" }
       Size = { Get-TwDirBytes "$env:SystemDrive\Windows.old" }
       Run  = {
           $root = "$env:SystemDrive\Windows.old"
           if (-not (Test-Path -LiteralPath $root)) { return [int64]0 }
           $before = Get-TwFreeSpace
           $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\Previous Installations'
           $prior = Get-TwRegValue $vc 'StateFlags0777'
           try {
               Set-TwRegValue $vc 'StateFlags0777' 2
               Start-Process -FilePath "$env:SystemRoot\System32\cleanmgr.exe" -ArgumentList '/sagerun:777' -Wait -ErrorAction Stop
           } finally { Set-TwRegValue $vc 'StateFlags0777' $prior }
           if (Test-Path -LiteralPath $root) { Write-TwLog (Get-TwText 'clean.retained') 'WARN' }
           [math]::Max([int64]0, (Get-TwFreeSpace) - $before) } }

    @{ Id = 'shader'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.shader.name')
       Desc = (Get-TwText 'clean.shader.desc')
       Available = { (Test-TwPlainFolder "$env:LOCALAPPDATA\D3DSCache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\NVIDIA\DXCache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\AMD\DxCache") }
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\D3DSCache") + (Get-TwDirBytes "$env:LOCALAPPDATA\NVIDIA\DXCache") + (Get-TwDirBytes "$env:LOCALAPPDATA\AMD\DxCache") }
       Run  = { (Remove-TwFiles "$env:LOCALAPPDATA\D3DSCache") + (Remove-TwFiles "$env:LOCALAPPDATA\NVIDIA\DXCache") + (Remove-TwFiles "$env:LOCALAPPDATA\AMD\DxCache") } }
)

function Invoke-TwCleanup([string[]]$Ids) {
    $items = @($script:TwCleanup | Where-Object { $Ids -contains $_.Id })
    $total = [int64]0; $i = 0
    $freeBefore = Get-TwFreeSpace
    foreach ($c in $items) {
        $i++; Send-TwProgress ([int](100 * $i / [math]::Max(1, $items.Count))) $c.Name
        if (-not (Test-TwAvailable $c)) { continue }
        Write-TwLog ((Get-TwText 'clean.run') -f $c.Name) 'STEP'
        try {
            $freed = [int64](@(& $c.Run) | Select-Object -Last 1)
            $total += $freed
            Write-TwLog ((Get-TwText 'clean.freed') -f (Format-TwSize $freed)) 'OK'
        } catch { Write-TwLog $_.Exception.Message 'ERR' }
    }
    $delta = (Get-TwFreeSpace) - $freeBefore
    Write-TwLog ((Get-TwText 'clean.result') -f (Format-TwSize $total), $env:SystemDrive, (Format-TwSize ([math]::Max([int64]0, $delta)))) 'OK'
    return $total
}
