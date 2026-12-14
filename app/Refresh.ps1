#requires -Version 5.1
# Launch one inventory read while the worker validates the catalog and inspects hardware.
function Start-TwStateReaders {
    $reader = [powershell]::Create()
    $null = $reader.AddScript({
        $probe = [Diagnostics.Stopwatch]::StartNew()
        $cache = @{ Packages = @(Get-AppxPackage -ErrorAction SilentlyContinue)
                    AppxVolume = [bool](Get-Command Get-AppxDefaultVolume -ErrorAction SilentlyContinue) }
        $appxMs = $probe.ElapsedMilliseconds; $probe.Restart()
        $cache.TaskInventory = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
        @{ Cache = $cache; Times = @{ Appx = $appxMs; Tasks = $probe.ElapsedMilliseconds } }
    })
    @{ PS = $reader; Pending = $reader.BeginInvoke() }
}
