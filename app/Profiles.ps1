#requires -Version 5.1
# Only identifiers travel. Values, script blocks, paths and flags always come from the installed catalog.
function Assert-TwProfile($Profile) {
    $invalid = Get-TwText 'profile.invalid'
    if ($Profile -isnot [pscustomobject] -or ($Profile.schema -isnot [int] -and $Profile.schema -isnot [long]) -or
        $Profile.schema -ne 1 -or $Profile.mode -isnot [string] -or $Profile.addons -isnot [array] -or
        $Profile.tweaks -isnot [array] -or -not $Profile.tweaks.Count -or $Profile.tweaks.Count -gt $script:TwCatalog.Count -or
        $Profile.addons.Count -ge $script:TwPresets.Count -or
        (@($Profile.PSObject.Properties.Name | Sort-Object) -join ',') -cne 'addons,mode,schema,tweaks') { throw $invalid }
    $modes = @($Profile.mode) + $Profile.addons
    $seen = @{}
    foreach ($mode in $modes) {
        if ($mode -isnot [string] -or $mode -cnotin $script:TwPresets.Id -or $seen.ContainsKey($mode)) { throw $invalid }
        $seen[$mode] = $true
    }
    if ('custom' -in $Profile.addons -or @(Get-TwPresetConflicts $modes).Count) { throw $invalid }
    $byId = @{}
    foreach ($t in $script:TwCatalog) { $byId[$t.Id] = $t }
    $items = @(foreach ($id in $Profile.tweaks) {
        if ($id -isnot [string] -or -not $byId.ContainsKey($id) -or $id -cne $byId[$id].Id) { throw $invalid }
        $item = $byId[$id]
        if ($item.Risk -eq 'Security' -or $item.EnableOnly -or $item.Appx -or $item.ConfirmOnly -or $item.NoPreset) { throw $invalid }
        $item
    })
    if (@(Test-TwCatalog $items).Count -or @(Test-TwPresets $script:TwPresets $script:TwCatalog).Count) { throw $invalid }
    # For named modes require the exact list, including unavailable entries on the exporting PC.
    # For custom, "tweaks" is the user's base selection. Add-ons remain separate.
    if ($Profile.mode -ne 'custom') {
        $resolved = Resolve-TwPresetSelection -PresetIds $modes -Catalog $script:TwCatalog -IncludeUnavailable
        if ((($resolved.TweakIds | Sort-Object) -join ',') -cne (($Profile.tweaks | Sort-Object) -join ',')) { throw $invalid }
    }
}

function Export-TwProfile([string]$Path, [string[]]$Modes, [string[]]$Picked = $script:TwSettings.customTweaks) {
    $ErrorActionPreference = 'Stop'
    if ($Path -notmatch '\.w11t\.json\z' -or -not $Modes.Count) { throw (Get-TwText 'profile.invalid') }
    $ids = if ($Modes[0] -eq 'custom') { $Picked }
           else { (Resolve-TwPresetSelection -PresetIds $Modes -Catalog $script:TwCatalog -IncludeUnavailable).TweakIds }
    $profile = [pscustomobject][ordered]@{
        schema = 1; mode = $Modes[0]; addons = @($Modes | Select-Object -Skip 1); tweaks = @($ids)
    }
    Assert-TwProfile $profile
    Write-TwJson $Path $profile
}

function Import-TwProfile([string]$Path) {
    $invalid = Get-TwText 'profile.invalid'
    $file = [IO.FileInfo]::new($Path)
    if ($Path -notmatch '\.w11t\.json\z' -or -not $file.Exists -or $file.Length -gt 65536) { throw $invalid }
    $raw = [IO.File]::ReadAllText($Path)
    # Flat JSON, no escapes, object payloads, duplicate or case-folded keys.
    if ($raw -cnotmatch '\A\s*\{[a-zA-Z0-9_.,:"\s\[\]-]*\}\s*\z' -or
        [regex]::Matches($raw, '"(?:schema|mode|addons|tweaks)"\s*:').Count -ne 4) { throw $invalid }
    try { $profile = $raw | ConvertFrom-Json -ErrorAction Stop } catch { throw $invalid }
    Assert-TwProfile $profile
    return $profile
}
