<#
.SYNOPSIS
    Read-only game reconnaissance script for the game-modding skill.
.DESCRIPTION
    Inspects a PC game directory and outputs structured schemaVersion=1 JSON to stdout
    (and optionally -OutJson in UTF-8 without BOM). Detects engine, Unity Mono vs IL2CPP,
    exact Unity version, mscorlib-based TargetFramework, IL2CPP metadata encryption magic,
    Unreal UE4 vs UE5 + IoStore + Pak signing + UE4SS Mods path, Godot, RPG Maker, Ren'Py,
    GameMaker, official mod support (Tier 0), Anti-Cheat, PE .bind (SteamStub), existing
    mod loaders/proxies, Steam appmanifest buildid/StateFlags, and candidate save paths.
    Exit codes: 0=OK, 1=Error, 2=Policy Blocked (e.g., WindowsApps).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$GameDir,

    [string]$OutJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Write-JsonResult {
    param([object]$Obj, [int]$Code, [string]$OutPath)
    $json = $Obj | ConvertTo-Json -Depth 10
    if ($OutPath) {
        $parent = Split-Path -Path $OutPath -Parent
        if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        [System.IO.File]::WriteAllText($OutPath, $json, [System.Text.UTF8Encoding]::new($false))
    }
    Write-Output $json
    exit $Code
}

function Get-PeSectionNames {
    param([string]$FilePath)
    $sections = [System.Collections.Generic.List[string]]::new()
    try {
        $fs = [System.IO.File]::OpenRead($FilePath)
        try {
            $buf = New-Object byte[] 4096
            $read = $fs.Read($buf, 0, $buf.Length)
            if ($read -lt 64) { return @() }
            if ($buf[0] -ne 0x4D -or $buf[1] -ne 0x5A) { return @() } # MZ
            $peOffset = [BitConverter]::ToInt32($buf, 0x3C)
            if ($peOffset -lt 0 -or ($peOffset + 24) -gt $read) { return @() }
            if ($buf[$peOffset] -ne 0x50 -or $buf[$peOffset + 1] -ne 0x45 -or $buf[$peOffset + 2] -ne 0 -or $buf[$peOffset + 3] -ne 0) {
                return @()
            }
            $numSections = [BitConverter]::ToUInt16($buf, $peOffset + 6)
            $optSize = [BitConverter]::ToUInt16($buf, $peOffset + 20)
            $secTableOffset = $peOffset + 24 + $optSize
            for ($i = 0; $i -lt $numSections; $i++) {
                $entryOff = $secTableOffset + ($i * 40)
                if (($entryOff + 8) -gt $read) { break }
                $name = [System.Text.Encoding]::ASCII.GetString($buf, $entryOff, 8).Trim([char]0)
                if ($name) { $sections.Add($name) }
            }
        } finally {
            $fs.Dispose()
        }
    } catch {
        return @()
    }
    return @($sections)
}

function Find-SteamManifest {
    param([string]$Dir)
    $curr = Get-Item -LiteralPath $Dir
    $gameFolderName = $curr.Name
    $probe = $curr
    $steamApps = $null
    while ($null -ne $probe) {
        if ($probe.Name -ieq "steamapps") {
            $steamApps = $probe.FullName
            break
        }
        $probe = $probe.Parent
    }
    if (-not $steamApps) { return $null }

    $acfs = @(Get-ChildItem -LiteralPath $steamApps -Filter "appmanifest_*.acf" -File -ErrorAction SilentlyContinue)
    foreach ($acf in $acfs) {
        $text = [System.IO.File]::ReadAllText($acf.FullName)
        if ($text -match '"installdir"\s+"([^"]+)"') {
            if ([string]::Equals($Matches[1], $gameFolderName, [System.StringComparison]::OrdinalIgnoreCase)) {
                $appId = if ($text -match '"appid"\s+"(\d+)"') { $Matches[1] } else { $null }
                $buildId = if ($text -match '"buildid"\s+"(\d+)"') { $Matches[1] } else { $null }
                $stateFlags = if ($text -match '"StateFlags"\s+"(\d+)"') { [int]$Matches[1] } else { $null }
                return [PSCustomObject]@{
                    manifestPath = $acf.FullName
                    appId        = $appId
                    buildId      = $buildId
                    stateFlags   = $stateFlags
                }
            }
        }
    }
    return $null
}

function Get-ExeFingerprint {
    param([string]$ExePath)
    if (-not $ExePath -or -not (Test-Path -LiteralPath $ExePath)) { return $null }
    $fi = Get-Item -LiteralPath $ExePath
    $hash = (Get-FileHash -LiteralPath $ExePath -Algorithm SHA256).Hash
    return [PSCustomObject]@{
        fileName       = $fi.Name
        size           = $fi.Length
        productVersion = $fi.VersionInfo.ProductVersion
        sha256         = $hash
    }
}

try {
    if (-not (Test-Path -LiteralPath $GameDir -PathType Container)) {
        Write-JsonResult ([PSCustomObject]@{
            schemaVersion = 1
            ok            = $false
            error         = "GameDir not found: $GameDir"
        }) 1 $OutJson
    }

    $resolvedGameDir = (Resolve-Path -LiteralPath $GameDir).Path
    $dirInfo = [System.IO.DirectoryInfo]::new($resolvedGameDir)
    $allFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
    foreach ($f in $dirInfo.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories)) {
        $allFiles.Add($f)
    }

    # Relative path lookup helper
    $relPaths = [System.Collections.Generic.List[string]]::new()
    $prefixLen = $resolvedGameDir.TrimEnd('\').Length + 1
    foreach ($f in $allFiles) {
        if ($f.FullName.Length -gt $prefixLen) {
            $relPaths.Add($f.FullName.Substring($prefixLen))
        }
    }

    $antiCheat = [System.Collections.Generic.List[string]]::new()
    $sysAntiCheat = [System.Collections.Generic.List[string]]::new()
    $drmSignals = [System.Collections.Generic.List[string]]::new()
    $existingLoaders = [System.Collections.Generic.List[string]]::new()
    $officialModSignals = [System.Collections.Generic.List[string]]::new()
    $archiveFormats = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $candidateSaves = [System.Collections.Generic.List[string]]::new()

    # Check WindowsApps (Xbox / Game Pass locked)
    $isWindowsApps = $resolvedGameDir -match "\\WindowsApps\\"
    if ($isWindowsApps) {
        $drmSignals.Add("WindowsAppsLockedStorefront")
    }

    # System-level anti-cheat (separate from game-level)
    $vgk = Get-Service -Name "vgk" -ErrorAction SilentlyContinue
    if ($vgk) { $sysAntiCheat.Add("vgk ($($vgk.Status))") }

    # Game-level Anti-Cheat (do NOT flag EOSSDK-Win64-Shipping.dll)
    foreach ($rp in $relPaths) {
        if ($rp -match "(^|\\)(EasyAntiCheat|EasyAntiCheat_EOS)(\\|$)" -or $rp -match "(^|\\)(start_protected_game\.exe|EasyAntiCheat_EOS_Setup\.exe)$") {
            if (-not $antiCheat.Contains("EasyAntiCheat")) { $antiCheat.Add("EasyAntiCheat") }
        }
        if ($rp -match "(^|\\)BattlEye(\\|$)" -or $rp -match "(^|\\)BEService.*\.exe$") {
            if (-not $antiCheat.Contains("BattlEye")) { $antiCheat.Add("BattlEye") }
        }
    }

    # Existing mod loaders / proxy DLLs
    $loaderNames = @("winhttp.dll", "version.dll", "dwmapi.dll", "xinput1_3.dll", "dxgi.dll", "d3d11.dll", "doorstop_config.ini")
    foreach ($ln in $loaderNames) {
        if (Test-Path -LiteralPath (Join-Path $resolvedGameDir $ln)) {
            $existingLoaders.Add($ln)
        }
    }
    if (Test-Path -LiteralPath (Join-Path $resolvedGameDir "BepInEx")) { $existingLoaders.Add("BepInEx/") }
    if (Test-Path -LiteralPath (Join-Path $resolvedGameDir "MelonLoader")) { $existingLoaders.Add("MelonLoader/") }
    if ($relPaths | Where-Object { $_ -match "(^|\\)ue4ss(\\|$)" } | Select-Object -First 1) { $existingLoaders.Add("ue4ss/") }

    # Official mod support signals (Tier 0 hints)
    foreach ($rp in $relPaths) {
        if ($rp -match "(^|\\)(Mods|ModKit|CreationKit|Workshop)(\\|$)" -or $rp -match "(^|\\)Defs(\\|$)") {
            $sig = ($rp -split '\\')[0]
            if (-not $officialModSignals.Contains($sig)) { $officialModSignals.Add($sig) }
        }
    }

    # Archive formats
    foreach ($f in $allFiles) {
        $ext = $f.Extension.ToLowerInvariant()
        if ($ext -in @(".pak", ".utoc", ".ucas", ".sig", ".pck", ".rpa", ".assets", ".bundle", ".gpak", ".zip", ".sqlite", ".db")) {
            [void]$archiveFormats.Add($ext)
        }
    }

    # Engine detection
    $engine = "Unknown"
    $subEngine = "Unknown"
    $engineVersion = $null
    $targetFramework = $null
    $metadataPossiblyEncrypted = $false
    $il2cppInteropReady = $false
    $ue4ssModsPath = $null
    $hasPakSigning = $archiveFormats.Contains(".sig")
    $hasIoStore = $archiveFormats.Contains(".utoc") -or $archiveFormats.Contains(".ucas")
    $primaryExe = $null

    $rootExes = @(Get-ChildItem -LiteralPath $resolvedGameDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch "UnityCrashHandler|Uninstall|CrashReport|start_protected_game" })
    if ($rootExes.Count -gt 0) { $primaryExe = ($rootExes | Sort-Object Length -Descending | Select-Object -First 1).FullName }

    $unityManagedDll = $allFiles | Where-Object { $_.FullName -match "_Data\\Managed\\Assembly-CSharp\.dll$" } | Select-Object -First 1
    $unityGameAssembly = Test-Path -LiteralPath (Join-Path $resolvedGameDir "GameAssembly.dll")
    $unityMetadata = $allFiles | Where-Object { $_.FullName -match "_Data\\il2cpp_data\\Metadata\\global-metadata\.dat$" } | Select-Object -First 1
    $unrealShipping = $allFiles | Where-Object { $_.Name -match "-Win64-Shipping\.exe$" } | Select-Object -First 1
    $godotPck = $allFiles | Where-Object { $_.Extension -ieq ".pck" } | Select-Object -First 1
    $rpgMakerPlugins = $allFiles | Where-Object { $_.FullName -match "(^|\\)(www\\)?js\\plugins\.js$" } | Select-Object -First 1
    $renpyRpa = $allFiles | Where-Object { $_.Extension -ieq ".rpa" } | Select-Object -First 1
    $gmDataWin = $allFiles | Where-Object { $_.Name -ieq "data.win" } | Select-Object -First 1

    if ($unityGameAssembly -and $unityMetadata) {
        $engine = "Unity"
        $subEngine = "IL2CPP"
        $targetFramework = "net6.0"

        # Check global-metadata.dat magic: AF 1B B1 FA
        try {
            $mfs = [System.IO.File]::OpenRead($unityMetadata.FullName)
            try {
                $hdr = New-Object byte[] 4
                if ($mfs.Read($hdr, 0, 4) -eq 4) {
                    if ($hdr[0] -ne 0xAF -or $hdr[1] -ne 0x1B -or $hdr[2] -ne 0xB1 -or $hdr[3] -ne 0xFA) {
                        $metadataPossiblyEncrypted = $true
                    }
                }
            } finally { $mfs.Dispose() }
        } catch {}

        $interopDir = Join-Path $resolvedGameDir "BepInEx\interop"
        if ((Test-Path -LiteralPath $interopDir) -and (@(Get-ChildItem -LiteralPath $interopDir -Filter "*.dll" -File -ErrorAction SilentlyContinue).Count -gt 0)) {
            $il2cppInteropReady = $true
        }
    } elseif ($unityManagedDll) {
        $engine = "Unity"
        $subEngine = "Mono"
        $managedDir = $unityManagedDll.Directory.FullName
        $mscorlibPath = Join-Path $managedDir "mscorlib.dll"
        $hasNetStandard = Test-Path -LiteralPath (Join-Path $managedDir "netstandard.dll")
        if (Test-Path -LiteralPath $mscorlibPath) {
            try {
                $asmName = [System.Reflection.AssemblyName]::GetAssemblyName($mscorlibPath)
                if ($asmName.Version.Major -eq 2) {
                    $targetFramework = "net35"
                } elseif ($hasNetStandard) {
                    $targetFramework = "netstandard2.0"
                } else {
                    $targetFramework = "net46"
                }
            } catch {
                $targetFramework = if ($hasNetStandard) { "netstandard2.0" } else { "net46" }
            }
        }
    } elseif ($unrealShipping -or $archiveFormats.Contains(".pak")) {
        $engine = "Unreal"
        if ($unrealShipping) {
            $primaryExe = $unrealShipping.FullName
            # Detect UE4 vs UE5 string marker in Shipping exe (read in chunks)
            try {
                $textScan = [System.IO.File]::ReadAllText($unrealShipping.FullName, [System.Text.Encoding]::ASCII)
                if ($textScan -match '\+\+UE5\+Release-(5\.\d+)') {
                    $subEngine = "UE5"
                    $engineVersion = $Matches[1]
                } elseif ($textScan -match '\+\+UE4\+Release-(4\.\d+)') {
                    $subEngine = "UE4"
                    $engineVersion = $Matches[1]
                } else {
                    $subEngine = "UE4/UE5"
                }
            } catch {
                $subEngine = "UE4/UE5"
            }

            $binWin64 = $unrealShipping.Directory.FullName
            if (Test-Path -LiteralPath (Join-Path $binWin64 "ue4ss\Mods")) {
                $ue4ssModsPath = Join-Path $binWin64 "ue4ss\Mods"
            } elseif (Test-Path -LiteralPath (Join-Path $binWin64 "Mods")) {
                $ue4ssModsPath = Join-Path $binWin64 "Mods"
            } else {
                $ue4ssModsPath = Join-Path $binWin64 "ue4ss\Mods"
            }
        } else {
            $subEngine = "UE4/UE5"
        }
    } elseif ($godotPck) {
        $engine = "Godot"
        $subEngine = "Godot"
    } elseif ($rpgMakerPlugins) {
        $engine = "RPGMaker"
        $subEngine = "MV/MZ"
    } elseif ($renpyRpa) {
        $engine = "RenPy"
        $subEngine = "RenPy"
    } elseif ($gmDataWin) {
        $engine = "GameMaker"
        $subEngine = "VM_or_YYC"
    } else {
        $dataFiles = @($allFiles | Where-Object { $_.Extension -in @(".json", ".xml", ".csv", ".lua", ".yaml") })
        if ($dataFiles.Count -gt 5) {
            $engine = "DataDriven"
            $subEngine = "LooseData"
        }
    }

    # Unity exact version (ProductVersion of UnityPlayer.dll, fallback to globalgamemanagers) & app.info save path
    if ($engine -eq "Unity") {
        $upDll = Join-Path $resolvedGameDir "UnityPlayer.dll"
        if (Test-Path -LiteralPath $upDll) {
            $pv = (Get-Item -LiteralPath $upDll).VersionInfo.ProductVersion
            if ($pv -match '(\d+\.\d+\.\d+[a-z]\d+)') { $engineVersion = $Matches[1] }
            elseif ($pv) { $engineVersion = $pv.Trim() }
        }
        if (-not $engineVersion) {
            $ggm = $allFiles | Where-Object { $_.Name -ieq "globalgamemanagers" } | Select-Object -First 1
            if ($ggm) {
                try {
                    $bytes = New-Object byte[] 256
                    $gfs = [System.IO.File]::OpenRead($ggm.FullName)
                    try { $cnt = $gfs.Read($bytes, 0, $bytes.Length) } finally { $gfs.Dispose() }
                    $ascii = [System.Text.Encoding]::ASCII.GetString($bytes, 0, $cnt)
                    if ($ascii -match '(\d+\.\d+\.\d+[a-z]\d+)') { $engineVersion = $Matches[1] }
                } catch {}
            }
        }
        $appInfo = $allFiles | Where-Object { $_.Name -ieq "app.info" } | Select-Object -First 1
        if ($appInfo) {
            $lines = @(Get-Content -LiteralPath $appInfo.FullName -ErrorAction SilentlyContinue)
            if ($lines.Count -ge 2) {
                $unitySave = Join-Path $env:USERPROFILE "AppData\LocalLow\$($lines[0].Trim())\$($lines[1].Trim())"
                $candidateSaves.Add($unitySave)
            }
        }
    }

    # PE Header checks on root exe AND Unreal Shipping exe
    $exesToScan = @()
    if ($rootExes.Count -gt 0) { $exesToScan += $rootExes[0].FullName }
    if ($unrealShipping -and ($exesToScan -notcontains $unrealShipping.FullName)) { $exesToScan += $unrealShipping.FullName }

    foreach ($exePath in $exesToScan) {
        $secNames = @(Get-PeSectionNames -FilePath $exePath)
        if ($secNames -contains ".bind") {
            if (-not $drmSignals.Contains("SteamStub(.bind)")) { $drmSignals.Add("SteamStub(.bind)") }
        }
        $exeSize = (Get-Item -LiteralPath $exePath).Length
        if ($exeSize -gt 104857600 -and ($secNames | Where-Object { $_ -match '^\.(arch|denuvo|vmp)' })) {
            if (-not $drmSignals.Contains("possibleDenuvo(low-confidence)")) { $drmSignals.Add("possibleDenuvo(low-confidence)") }
        }
    }
    if ($hasPakSigning) { $drmSignals.Add("UnrealPakSigning(.sig)") }

    # Storefront detection (Steam upward walk, GOG, Epic)
    $steamInfo = Find-SteamManifest -Dir $resolvedGameDir
    $storefront = "Standalone/Unknown"
    if ($isWindowsApps) { $storefront = "Xbox/WindowsApps" }
    elseif ($steamInfo) { $storefront = "Steam" }
    elseif (Get-ChildItem -LiteralPath $resolvedGameDir -Filter "goggame-*.info" -File -ErrorAction SilentlyContinue) { $storefront = "GOG" }

    # Recommended Tier
    $recommendedTier = 4
    if ($isWindowsApps) {
        $recommendedTier = 4
    } elseif ($officialModSignals.Count -gt 0) {
        $recommendedTier = 0
    } elseif ($engine -eq "DataDriven") {
        $recommendedTier = 1
    } elseif ($engine -in @("Godot", "RPGMaker", "RenPy") -or ($engine -eq "Unity" -and $subEngine -eq "Mono")) {
        $recommendedTier = 2
    } elseif (($engine -eq "Unity" -and $subEngine -eq "IL2CPP") -or $engine -eq "Unreal" -or $engine -eq "GameMaker") {
        $recommendedTier = 3
    }

    $result = [PSCustomObject]@{
        schemaVersion             = 1
        ok                        = $true
        gameDir                   = $resolvedGameDir
        storefront                = $storefront
        engine                    = $engine
        subEngine                 = $subEngine
        engineVersion             = $engineVersion
        targetFramework           = $targetFramework
        recommendedTier           = $recommendedTier
        metadataPossiblyEncrypted = $metadataPossiblyEncrypted
        il2cppInteropReady        = $il2cppInteropReady
        hasIoStore                = $hasIoStore
        hasPakSigning             = $hasPakSigning
        ue4ssModsPath             = $ue4ssModsPath
        steamAppId                = if ($steamInfo) { $steamInfo.appId } else { $null }
        steamBuildId              = if ($steamInfo) { $steamInfo.buildId } else { $null }
        steamStateFlags           = if ($steamInfo) { $steamInfo.stateFlags } else { $null }
        primaryExeFingerprint     = Get-ExeFingerprint -ExePath $primaryExe
        officialModSupportSignals = @($officialModSignals)
        antiCheatDetected         = @($antiCheat)
        systemAntiCheatServices   = @($sysAntiCheat)
        drmAndSigningSignals      = @($drmSignals)
        existingModLoaders        = @($existingLoaders)
        archiveFormats            = @($archiveFormats)
        candidateSaveDirs         = @($candidateSaves)
    }

    $exitCode = if ($isWindowsApps) { 2 } else { 0 }
    Write-JsonResult $result $exitCode $OutJson
} catch {
    Write-JsonResult ([PSCustomObject]@{
        schemaVersion = 1
        ok            = $false
        error         = $_.Exception.Message
    }) 1 $OutJson
}
