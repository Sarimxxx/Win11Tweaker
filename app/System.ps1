#requires -Version 5.1
# Platform data is cheap enough for catalog construction. Hardware runs in the status worker.
function Get-TwEdition([string]$Id) {
    switch -Regex ($Id) {
        '^(IoTEnterpriseS|EnterpriseS(N|Eval|NEval)?$)' { return 'LTSC' }
        '^Core'         { return 'Home' }
        '^Professional' { return 'Pro' }
        'Enterprise'    { return 'Enterprise' }
        default         { if ($Id) { return $Id }; return 'Unknown' }
    }
}

function Get-TwSystemDiskType {
    # DiskNumber alone is not a reliable physical disk ID (RAID, VHD, Storage Spaces).
    $ns = 'root\Microsoft\Windows\Storage'
    try {
        $letter = $env:SystemDrive.TrimEnd(':')
        $part = Get-CimInstance -Namespace $ns -ClassName MSFT_Partition -Filter "DriveLetter='$letter'" -ErrorAction Stop
        if ($null -eq $part.DiskNumber) { return 'Unknown' }
        $disk = Get-CimInstance -Namespace $ns -ClassName MSFT_Disk -Filter "Number=$($part.DiskNumber)" -ErrorAction Stop
        if (-not $disk.UniqueId) { return 'Unknown' }
        $media = @(Get-CimInstance -Namespace $ns -ClassName MSFT_PhysicalDisk -Property UniqueId, MediaType -ErrorAction Stop |
            Where-Object { $_.UniqueId -eq $disk.UniqueId })
        if ($media.Count -eq 1) {
            switch ([int]$media[0].MediaType) { 3 { return 'HDD' } 4 { return 'SSD' } }
        }
    } catch { return 'Unknown' }
    return 'Unknown'
}

function Get-TwGraphicsControllers {
    if (-not $script:TwCache.ContainsKey('Controllers')) {
        $script:TwCache.Controllers = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    }
    $script:TwCache.Controllers
}

function Get-TwGpuInfo($Controllers) {
    $vendors = @()
    $integrated = $false
    $discrete = $false
    $uncertain = $false
    foreach ($gpu in $Controllers) {
        if ($gpu.ConfigManagerErrorCode -or ($gpu.PNPDeviceID -notlike 'PCI\*' -and $gpu.Name -notmatch 'Adreno')) { continue }
        $vendor = switch -Regex ($gpu.PNPDeviceID) {
            'VEN_10DE' { 'NVIDIA'; break }
            'VEN_1002' { 'AMD'; break }
            'VEN_8086' { 'Intel'; break }
            default { if ($gpu.Name -match 'Adreno') { 'Qualcomm' } else { $gpu.AdapterCompatibility } }
        }
        if ($vendor -and $vendor -notin $vendors) { $vendors += $vendor }
        # Do not treat a second display controller or a change of vendor as proof of hybrid graphics.
        if ($vendor -eq 'NVIDIA' -or $gpu.Name -match 'Radeon.*(RX |Pro W)|Arc.*\b[AB]\d{3}|Iris Xe MAX') {
            $discrete = $true
        } elseif ($gpu.Name -match 'Intel.*(U?HD|Iris|Arc.*Graphics|Graphics$)|Radeon.*(Vega.*Graphics|\d{3,4}M\b|R[357] Graphics)|Radeon(\(TM\))? Graphics|Adreno') {
            $integrated = $true
        } else { $uncertain = $true }
    }
    $hybrid = $null
    if ($integrated -and $discrete) { $hybrid = $true }
    elseif ($vendors.Count -and -not $uncertain) { $hybrid = $false }
    [pscustomobject]@{ Vendors = $vendors; Hybrid = $hybrid }
}

function Get-TwSystemInfo([switch]$PlatformOnly) {
    if ($script:TwSystemInfo) { return $script:TwSystemInfo }
    if (-not $script:TwPlatform) {
        $nt = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        $build = [int]$nt.CurrentBuildNumber
        $os = 'Unknown'
        if ($nt.InstallationType -eq 'Client') {
            if ($build -ge 22000) { $os = 'Win11' }
            elseif ($build -ge 10240) { $os = 'Win10' }
        }
        $arch = $env:PROCESSOR_ARCHITECTURE
        if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
        $script:TwPlatform = [pscustomobject]@{
            Os = $os; Build = $build; UBR = $nt.UBR; Edition = Get-TwEdition $nt.EditionID
            DisplayVersion = $nt.DisplayVersion; Language = (Get-UICulture).Name
            Architecture = if ($arch -eq 'AMD64') { 'x64' } else { $arch }
        }
    }
    if ($PlatformOnly) { return $script:TwPlatform }

    $platform = $script:TwPlatform
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    $cpu = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction SilentlyContinue
    $bios = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
    $model = "$($bios.SystemManufacturer) $($bios.SystemProductName)".Trim()
    if ($cs) { $model = "$($cs.Manufacturer) $($cs.Model)".Trim() }
    $sandbox = $env:USERNAME -eq 'WDAGUtilityAccount' -or $model -match 'Windows Sandbox'
    $vm = $sandbox -or $model -match 'Virtual Machine|VMware|VirtualBox|KVM|QEMU|Xen|Parallels|HVM domU|Google Compute Engine|Amazon EC2'
    $controllers = @(Get-TwGraphicsControllers)
    $gpu = Get-TwGpuInfo $controllers
    $battery = $null
    try { $battery = [bool](Get-CimInstance Win32_Battery -ErrorAction Stop) } catch {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $charge = [Windows.Forms.SystemInformation]::PowerStatus.BatteryChargeStatus
            if ($charge -ne 'Unknown') { $battery = -not ($charge -band [Windows.Forms.BatteryChargeStatus]::NoSystemBattery) }
        } catch { $battery = $null }
    }
    $bytes = $cs.TotalPhysicalMemory
    if (-not $bytes) {
        try {
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
            $bytes = [Microsoft.VisualBasic.Devices.ComputerInfo]::new().TotalPhysicalMemory
        } catch { $bytes = $null }
    }
    $ram = if ($bytes) { [math]::Round($bytes / 1GB, 1) }
    $cpuVendor = switch -Regex ($cpu.VendorIdentifier) {
        'Intel' { 'Intel' }
        'AMD' { 'AMD' }
        default { if ($cpu.ProcessorNameString -match 'Qualcomm|Snapdragon') { 'Qualcomm' } else { $cpu.VendorIdentifier } }
    }
    $script:TwSystemInfo = [pscustomobject]@{
        Os = $platform.Os; Build = $platform.Build; UBR = $platform.UBR; Edition = $platform.Edition
        DisplayVersion = $platform.DisplayVersion; Architecture = $platform.Architecture; Language = $platform.Language
        Model = $model; HasBattery = $battery
        DeviceType = if ($null -eq $battery) { 'Unknown' } elseif ($battery) { 'Laptop' } else { 'PC' }
        Cpu = ([string]$cpu.ProcessorNameString).Trim()
        CpuVendor = $cpuVendor
        Gpu = ($controllers.Name -join ' + '); GpuVendors = $gpu.Vendors; HybridGpu = $gpu.Hybrid
        RamGB = $ram
        SystemDisk = Get-TwSystemDiskType
        Admin = Test-TwAdmin; Sandbox = $sandbox; VM = $vm
    }
    return $script:TwSystemInfo
}
