<#
.SYNOPSIS
    Multi-flag game state & Steam-update drift detector for game-modding.
.DESCRIPTION
    Compares current GameDir state (running processes, Steam buildid & StateFlags,
    target file SHA256 hashes, ledger.json entries, and inventory) against backup manifest.json.
    Outputs schemaVersion=1 JSON with a multi-flag array (e.g., GAME_UPDATED, LEDGER_FILES_PRESENT,
    TARGET_MODIFIED, UNTRACKED_ADDED, UNTRACKED_MODIFIED, GAME_RUNNING, STEAM_UPDATING, CLEAN).
    Exit codes: 0=CLEAN or expected ledger state, 1=Error, 3=Drift/Update/Running detected.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BackupDir
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$DefaultIgnoreRegex = '(?i)(^|\\)(Logs|Saved|CrashDumps)(\\|$)|\.log$|(^|\\)BepInEx\\(cache|config|interop)(\\|$)|(^|\\)ue4ss\\[^\\]+\.log$'

function Write-JsonOut {
    param([object]$Obj, [int]$Code)
    Write-Output ($Obj | ConvertTo-Json -Depth 10)
    exit $Code
}

function Normalize-RelPath {
    param([string]$Rel)
    return $Rel.Replace('/', '\').TrimStart('\')
}

function Get-SteamInfo {
    param([string]$ResolvedGameDir)
    $curr = Get-Item -LiteralPath $ResolvedGameDir
    $folderName = $curr.Name
    $probe = $curr
    $steamApps = $null
    while ($null -ne $probe) {
        if ($probe.Name -ieq "steamapps") { $steamApps = $probe.FullName; break }
        $probe = $probe.Parent
    }
    if (-not $steamApps) { return $null }
    foreach ($acf in @(Get-ChildItem -LiteralPath $steamApps -Filter "appmanifest_*.acf" -File -ErrorAction SilentlyContinue)) {
        $txt = [System.IO.File]::ReadAllText($acf.FullName)
        if ($txt -match '"installdir"\s+"([^"]+)"' -and [string]::Equals($Matches[1], $folderName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [PSCustomObject]@{
                appId      = if ($txt -match '"appid"\s+"(\d+)"') { $Matches[1] } else { $null }
                buildId    = if ($txt -match '"buildid"\s+"(\d+)"') { $Matches[1] } else { $null }
                stateFlags = if ($txt -match '"StateFlags"\s+"(\d+)"') { [int]$Matches[1] } else { $null }
            }
        }
    }
    return $null
}

try {
    $manifestPath = Join-Path $BackupDir "manifest.json"
    $ledgerPath = Join-Path $BackupDir "ledger.json"
    if (-not (Test-Path -LiteralPath $manifestPath)) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "manifest.json not found in $BackupDir." }) 1
    }

    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $gameDir = $manifest.gameDir
    if (-not (Test-Path -LiteralPath $gameDir -PathType Container)) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "GameDir no longer exists: $gameDir" }) 1
    }

    $flags = [System.Collections.Generic.List[string]]::new()

    # 1. Check running process
    $runningProc = $null
    $prefix = $gameDir.TrimEnd('\') + '\'
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try {
            $exe = $p.MainModule.FileName
            if ($exe -and $exe.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                $runningProc = $p.ProcessName
                break
            }
        } catch {}
    }
    if ($runningProc) { $flags.Add("GAME_RUNNING") }

    # 2. Check Steam buildid & StateFlags (or primaryExe fallback)
    $steamNow = Get-SteamInfo -ResolvedGameDir $gameDir
    if ($steamNow -and $null -ne $steamNow.stateFlags -and $steamNow.stateFlags -ne 4) {
        $flags.Add("STEAM_UPDATING")
    }
    $gameUpdated = $false
    if ($manifest.steamBuildId -and $steamNow -and $steamNow.buildId -and ($manifest.steamBuildId -ne $steamNow.buildId)) {
        $gameUpdated = $true
    } elseif (-not $manifest.steamBuildId -and $manifest.primaryExeFingerprint) {
        $exePath = Join-Path $gameDir $manifest.primaryExeFingerprint.fileName
        if (Test-Path -LiteralPath $exePath) {
            $nowHash = (Get-FileHash -LiteralPath $exePath -Algorithm SHA256).Hash
            if ($nowHash -ne $manifest.primaryExeFingerprint.sha256) { $gameUpdated = $true }
        }
    }
    if ($gameUpdated) { $flags.Add("GAME_UPDATED") }

    # 3. Check ledger files
    $ledger = if (Test-Path -LiteralPath $ledgerPath) {
        Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } else {
        [PSCustomObject]@{ schemaVersion = 1; entries = @() }
    }
    $ledgerSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $ledgerPresent = [System.Collections.Generic.List[string]]::new()
    foreach ($e in @($ledger.entries)) {
        $norm = Normalize-RelPath $e
        [void]$ledgerSet.Add($norm)
        if (Test-Path -LiteralPath (Join-Path $gameDir $norm)) { $ledgerPresent.Add($norm) }
    }
    if ($ledgerPresent.Count -gt 0) { $flags.Add("LEDGER_FILES_PRESENT") }

    # 4. Check backed-up target SHA256
    $targetModified = [System.Collections.Generic.List[string]]::new()
    $targetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($t in @($manifest.targets)) {
        $norm = Normalize-RelPath $t.path
        [void]$targetSet.Add($norm)
        $fp = Join-Path $gameDir $norm
        if (-not (Test-Path -LiteralPath $fp)) {
            $targetModified.Add("$norm (MISSING)")
        } else {
            $h = (Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash
            if ($h -ne $t.sha256) { $targetModified.Add($norm) }
        }
    }
    if ($targetModified.Count -gt 0) { $flags.Add("TARGET_MODIFIED") }

    # 5. Compare current inventory vs baseline
    $invMap = @{}
    foreach ($item in @($manifest.inventory)) { $invMap[$item.path.ToLowerInvariant()] = $item }

    $di = [System.IO.DirectoryInfo]::new($gameDir)
    $prefixLen = $gameDir.TrimEnd('\').Length + 1
    $untrackedAdded = [System.Collections.Generic.List[string]]::new()
    $untrackedModified = [System.Collections.Generic.List[string]]::new()

    foreach ($f in $di.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories)) {
        $rel = $f.FullName.Substring($prefixLen)
        if ($rel -match $DefaultIgnoreRegex) { continue }
        $k = $rel.ToLowerInvariant()
        if (-not $invMap.ContainsKey($k)) {
            if (-not $ledgerSet.Contains($rel)) { $untrackedAdded.Add($rel) }
        } else {
            $base = $invMap[$k]
            if (($f.Length -ne $base.size -or $f.LastWriteTimeUtc.ToString("o") -ne $base.lastWriteTimeUtc) -and (-not $targetSet.Contains($rel))) {
                $untrackedModified.Add($rel)
            }
        }
    }

    if ($untrackedAdded.Count -gt 0) { $flags.Add("UNTRACKED_ADDED") }
    if ($untrackedModified.Count -gt 0) { $flags.Add("UNTRACKED_MODIFIED") }

    if ($flags.Count -eq 0) { $flags.Add("CLEAN") }

    $hasAlert = ($flags -contains "GAME_UPDATED") -or ($flags -contains "GAME_RUNNING") -or ($flags -contains "STEAM_UPDATING") -or ($flags -contains "UNTRACKED_MODIFIED")
    $code = if ($hasAlert) { 3 } else { 0 }

    Write-JsonOut ([PSCustomObject]@{
        schemaVersion = 1
        ok            = $true
        flags         = @($flags)
        details       = [PSCustomObject]@{
            gameDir           = $gameDir
            runningProcess    = $runningProc
            baselineBuildId   = $manifest.steamBuildId
            currentBuildId    = if ($steamNow) { $steamNow.buildId } else { $null }
            ledgerPresent     = @($ledgerPresent)
            targetModified    = @($targetModified)
            untrackedAdded    = @($untrackedAdded)
            untrackedModified = @($untrackedModified)
        }
    }) $code
} catch {
    Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = $_.Exception.Message }) 1
}
