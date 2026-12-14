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
        try {
            if (-not (Test-TwPlainFolder $d)) { Write-TwLog ((Get-TwText 'clean.unsafe') -f $d) 'WARN'; continue }
            $entries = [IO.DirectoryInfo]::new($d).GetFileSystemInfos()
        } catch { Write-TwLog $_.Exception.Message 'WARN'; continue }
        foreach ($e in $entries) {
            if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                Write-TwLog ((Get-TwText 'clean.unsafe') -f $e.FullName) 'WARN'
                continue
            }
            if ($Exclude -contains $e.FullName) { continue }
            if ($e -is [IO.DirectoryInfo]) { $stack.Push($e.FullName) } else { $e }
        }
    }
}

# Use a checked handle for deletion. A second path lookup after validation would reopen the race.
function Initialize-TwCleanupFile {
    if ('TwCleanupFile' -as [type]) { return }
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class TwCleanupFile {
    const uint ListDirectory = 1, ReadAttributes = 0x80, DeleteAccess = 0x10000, OpenExisting = 3;
    const uint OpenReparsePoint = 0x00200000, BackupSemantics = 0x02000000;
    const int FileDispositionInfo = 4;
    [StructLayout(LayoutKind.Sequential)]
    struct FileInfo {
        public FileAttributes Attributes;
        public uint CreateLow, CreateHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFile(string path, uint access, FileShare share, IntPtr security,
        uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref int value, uint size);

    static FileInfo Inspect(SafeFileHandle handle) {
        if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
        FileInfo info;
        if (!GetFileInformationByHandle(handle, out info)) throw new Win32Exception(Marshal.GetLastWin32Error());
        return info;
    }

    public static long Remove(string root, string path, long olderThan) {
        string prefix = Path.GetFullPath(root).TrimEnd('\\') + "\\";
        string file = Path.GetFullPath(path);
        if (prefix.Length <= 3) return -1;
        if (!file.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return -1;
        if (file.IndexOf(':', 2) >= 0) return -1;
        // Open each component from the volume down without following links or sharing
        // write/delete access. Hold the entire chain until the leaf handle is closed.
        var parents = new Stack<SafeFileHandle>();
        try {
            for (int i = file.IndexOf('\\', 3); i >= 0; i = file.IndexOf('\\', i + 1)) {
                var dir = CreateFile(file.Substring(0, i), ReadAttributes | ListDirectory, FileShare.Read, IntPtr.Zero,
                                     OpenExisting, OpenReparsePoint | BackupSemantics, IntPtr.Zero);
                parents.Push(dir);
                var flags = Inspect(dir).Attributes;
                if ((flags & (FileAttributes.ReparsePoint | FileAttributes.Directory)) != FileAttributes.Directory) return -1;
            }
            using (var leaf = CreateFile(file, ReadAttributes | DeleteAccess, FileShare.Read, IntPtr.Zero,
                                         OpenExisting, OpenReparsePoint, IntPtr.Zero)) {
                var info = Inspect(leaf);
                if ((info.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Directory | FileAttributes.ReadOnly)) != 0) return -1;
                if (info.Links != 1) return -1;
                if ((((long)info.WriteHigh << 32) | info.WriteLow) >= olderThan) return 0;
                int remove = 1;
                if (!SetFileInformationByHandle(leaf, FileDispositionInfo, ref remove, sizeof(int)))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                return ((long)info.SizeHigh << 32) | info.SizeLow;
            }
        } finally {
            while (parents.Count != 0) parents.Pop().Dispose();
        }
    }
}
'@
}

function Test-TwCleanupRoot([string]$Path) {
    if (-not (Test-TwPlainFolder $Path)) { return $false }
    $root = [IO.Path]::GetFullPath($Path).TrimEnd('\') + '\'
    $shared = [IO.Path]::GetFullPath("$env:SystemRoot\Temp") + '\'
    return ($root.Length -gt 3 -and -not $root.StartsWith($shared, [StringComparison]::OrdinalIgnoreCase))
}

function Remove-TwFiles([string]$Path, [int]$MinAgeHours = 0, [string[]]$Exclude = @()) {
    if (-not (Test-TwCleanupRoot $Path)) {
        if (Test-Path -LiteralPath $Path) { Write-TwLog ((Get-TwText 'clean.unsafe') -f $Path) 'WARN' }
        return [int64]0
    }
    Initialize-TwCleanupFile
    $root = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $cut = [int64]::MaxValue
    if ($MinAgeHours -gt 0) { $cut = [DateTime]::UtcNow.AddHours(-$MinAgeHours).ToFileTimeUtc() }
    $freed = [int64]0
    foreach ($f in (Get-TwFilesSafe $root $Exclude)) {
        try {
            if ($f.LastWriteTimeUtc.ToFileTimeUtc() -ge $cut) { continue }
            $removed = [TwCleanupFile]::Remove($root, $f.FullName, $cut)
            if ($removed -lt 0) { Write-TwLog ((Get-TwText 'clean.unsafe') -f $f.FullName) 'WARN'; continue }
            $freed += $removed
        } catch { Write-TwLog "$($f.FullName) - $($_.Exception.GetBaseException().Message)" 'WARN' }
    }
    # Leave empty directories in place. No recursive deletion of a user-writable tree.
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
       What = (Get-TwText 'clean.temp.what')
       Affects = (Get-TwText 'clean.temp.affects')
       Targets = @('%TEMP%\* (> 24h)')
       Available = { Test-TwCleanupRoot $env:TEMP }
       Size = { Get-TwDirBytes $env:TEMP $script:TwTempExclude 1 }
       Run  = { Remove-TwFiles $env:TEMP 24 $script:TwTempExclude } }

    @{ Id = 'do'; Rec = $true; Name = (Get-TwText 'clean.do.name')
       Desc = (Get-TwText 'clean.do.desc')
       What = (Get-TwText 'clean.do.what')
       Affects = (Get-TwText 'clean.do.affects')
       Targets = @('%SystemRoot%\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache')
       Available = { [bool](Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) }
       Size = { try { [int64](Get-DeliveryOptimizationPerfSnap -ErrorAction Stop).CacheSizeBytes } catch { [int64]0 } }
       Run  = { $b = try { [int64](Get-DeliveryOptimizationPerfSnap -ErrorAction Stop).CacheSizeBytes } catch { [int64]0 }; Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue; $b } }

    @{ Id = 'dumps'; Rec = $true; Name = (Get-TwText 'clean.dumps.name')
       Desc = (Get-TwText 'clean.dumps.desc')
       What = (Get-TwText 'clean.dumps.what')
       Affects = (Get-TwText 'clean.dumps.affects')
       Targets = @('%LOCALAPPDATA%\CrashDumps', '%SystemRoot%\Minidump', '%SystemRoot%\LiveKernelReports', '%SystemRoot%\MEMORY.DMP')
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\CrashDumps") + (Get-TwDirBytes "$env:SystemRoot\Minidump") + (Get-TwDirBytes "$env:SystemRoot\LiveKernelReports") +
                $(if (Test-Path "$env:SystemRoot\MEMORY.DMP") { (Get-Item "$env:SystemRoot\MEMORY.DMP" -Force).Length } else { 0 }) }
       Run  = {
           $f = (Remove-TwFiles "$env:LOCALAPPDATA\CrashDumps") + (Remove-TwFiles "$env:SystemRoot\Minidump") + (Remove-TwFiles "$env:SystemRoot\LiveKernelReports")
           if (Test-Path "$env:SystemRoot\MEMORY.DMP") { $len = (Get-Item "$env:SystemRoot\MEMORY.DMP" -Force).Length; Remove-Item "$env:SystemRoot\MEMORY.DMP" -Force -ErrorAction SilentlyContinue; if (-not (Test-Path "$env:SystemRoot\MEMORY.DMP")) { $f += $len } }
           $f } }

    @{ Id = 'wer'; Rec = $true; Name = (Get-TwText 'clean.wer.name')
       Desc = (Get-TwText 'clean.wer.desc')
       What = (Get-TwText 'clean.wer.what')
       Affects = (Get-TwText 'clean.wer.affects')
       Targets = @('%ProgramData%\Microsoft\Windows\WER', '%LOCALAPPDATA%\Microsoft\Windows\WER')
       Size = { (Get-TwDirBytes "$env:ProgramData\Microsoft\Windows\WER") + (Get-TwDirBytes "$env:LOCALAPPDATA\Microsoft\Windows\WER") }
       Run  = { (Remove-TwFiles "$env:ProgramData\Microsoft\Windows\WER") + (Remove-TwFiles "$env:LOCALAPPDATA\Microsoft\Windows\WER") } }

    @{ Id = 'chrome'; Rec = $true; Name = (Get-TwText 'clean.chrome.name')
       Desc = (Get-TwText 'clean.chrome.desc')
       What = (Get-TwText 'clean.chrome.what')
       Affects = (Get-TwText 'clean.chrome.affects')
       Targets = @('%LOCALAPPDATA%\Google\Chrome\User Data\*\Cache', '%LOCALAPPDATA%\Google\Chrome\User Data\*\Code Cache', '%LOCALAPPDATA%\Google\Chrome\User Data\*\GPUCache')
       Available = { @(Get-TwChromeCacheDirs).Count -gt 0 }
       Size = { $s = [int64]0; foreach ($p in Get-TwChromeCacheDirs) { $s += Get-TwDirBytes $p }; $s }
       Run  = {
           if (Get-Process chrome -ErrorAction SilentlyContinue) { Write-TwLog ((Get-TwText 'clean.busy') -f 'Chrome') 'WARN'; return [int64]0 }
           $f = [int64]0; foreach ($p in Get-TwChromeCacheDirs) { $f += Remove-TwFiles $p }; $f } }

    @{ Id = 'ubisoft'; Rec = $true; Name = (Get-TwText 'clean.ubisoft.name')
       Desc = (Get-TwText 'clean.ubisoft.desc')
       What = (Get-TwText 'clean.ubisoft.what')
       Affects = (Get-TwText 'clean.ubisoft.affects')
       Targets = @('%ProgramData%\Ubisoft\Ubisoft Game Launcher\patch')
       Available = { Test-TwPlainFolder "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" }
       Size = { Get-TwDirBytes "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" }
       Run  = {
           if (Get-Process upc, UbisoftConnect -ErrorAction SilentlyContinue) { Write-TwLog ((Get-TwText 'clean.busy') -f 'Ubisoft Connect') 'WARN'; return [int64]0 }
           Remove-TwFiles "$env:ProgramData\Ubisoft\Ubisoft Game Launcher\patch" } }

    @{ Id = 'nvapp'; Rec = $true; Name = (Get-TwText 'clean.nvapp.name')
       Desc = (Get-TwText 'clean.nvapp.desc')
       What = (Get-TwText 'clean.nvapp.what')
       Affects = (Get-TwText 'clean.nvapp.affects')
       Targets = @('%ProgramData%\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd')
       Available = { Test-TwPlainFolder "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" }
       Size = { Get-TwDirBytes "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" }
       Run  = { Remove-TwFiles "$env:ProgramData\NVIDIA Corporation\NVIDIA App\UpdateFramework\ota-artifacts\grd" } }

    @{ Id = 'dism'; Rec = $true; Name = (Get-TwText 'clean.dism.name')
       Desc = (Get-TwText 'clean.dism.desc')
       What = (Get-TwText 'clean.dism.what')
       Affects = (Get-TwText 'clean.dism.affects')
       Targets = @('%SystemRoot%\WinSxS (DISM /StartComponentCleanup)')
       Size = { [int64]-1 }
       Run  = {
           $before = Get-TwFreeSpace
           $null = & dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart 2>&1
           Write-TwLog ((Get-TwText 'clean.dismcode') -f $LASTEXITCODE) $(if ($LASTEXITCODE -eq 0) { 'OK' } else { 'WARN' })
           [math]::Max([int64]0, (Get-TwFreeSpace) - $before) } }

    @{ Id = 'npm'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.npm.name')
       Desc = (Get-TwText 'clean.npm.desc')
       What = (Get-TwText 'clean.npm.what')
       Affects = (Get-TwText 'clean.npm.affects')
       Targets = @('%LOCALAPPDATA%\npm-cache\_cacache', '%LOCALAPPDATA%\npm-cache\_logs')
       Available = { (Test-TwPlainFolder "$env:LOCALAPPDATA\npm-cache\_cacache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\npm-cache\_logs") }
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\npm-cache\_cacache") + (Get-TwDirBytes "$env:LOCALAPPDATA\npm-cache\_logs") }
       Run  = { (Remove-TwFiles "$env:LOCALAPPDATA\npm-cache\_cacache") + (Remove-TwFiles "$env:LOCALAPPDATA\npm-cache\_logs") } }

    @{ Id = 'recycle'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.recycle.name')
       Desc = (Get-TwText 'clean.recycle.desc')
       What = (Get-TwText 'clean.recycle.what')
       Affects = (Get-TwText 'clean.recycle.affects')
       Targets = @('$Recycle.Bin')
       Size = { Get-TwRecycleBytes }
       Run  = { $b = Get-TwRecycleBytes; Clear-RecycleBin -Force -ErrorAction SilentlyContinue; $b } }

    @{ Id = 'winold'; Rec = $false; Danger = $true; Name = (Get-TwText 'clean.winold.name')
       Desc = (Get-TwText 'clean.winold.desc')
       What = (Get-TwText 'clean.winold.what')
       Affects = (Get-TwText 'clean.winold.affects')
       Targets = @('%SystemDrive%\Windows.old')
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
       What = (Get-TwText 'clean.shader.what')
       Affects = (Get-TwText 'clean.shader.affects')
       Targets = @('%LOCALAPPDATA%\D3DSCache', '%LOCALAPPDATA%\NVIDIA\DXCache', '%LOCALAPPDATA%\AMD\DxCache')
       Available = { (Test-TwPlainFolder "$env:LOCALAPPDATA\D3DSCache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\NVIDIA\DXCache") -or (Test-TwPlainFolder "$env:LOCALAPPDATA\AMD\DxCache") }
       Size = { (Get-TwDirBytes "$env:LOCALAPPDATA\D3DSCache") + (Get-TwDirBytes "$env:LOCALAPPDATA\NVIDIA\DXCache") + (Get-TwDirBytes "$env:LOCALAPPDATA\AMD\DxCache") }
       Run  = { (Remove-TwFiles "$env:LOCALAPPDATA\D3DSCache") + (Remove-TwFiles "$env:LOCALAPPDATA\NVIDIA\DXCache") + (Remove-TwFiles "$env:LOCALAPPDATA\AMD\DxCache") } }
)

function Get-TwCleanupSummary([object[]]$Items, [hashtable]$Selected, [hashtable]$Sizes) {
    $count = 0
    $bytes = [int64]0
    $hasUnknown = $false
    foreach ($c in @($Items)) {
        if (-not $c -or -not $Selected -or -not $Selected[$c.Id]) { continue }
        $count++
        if ($Sizes -and $Sizes.ContainsKey($c.Id)) {
            $v = [int64]$Sizes[$c.Id]
            if ($v -ge 0) { $bytes += $v } else { $hasUnknown = $true }
        } else {
            $hasUnknown = $true
        }
    }
    return [pscustomobject]@{ SelectedCount = $count; TotalBytes = $bytes; HasUnknown = $hasUnknown }
}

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
