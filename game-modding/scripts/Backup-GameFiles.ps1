<#
.SYNOPSIS
    Copy-on-touch backup, ledger tracking, and quarantine rollback for game-modding.
.DESCRIPTION
    Modes:
      -Init       : Creates baseline inventory (path/size/mtime), copies TargetFiles with SHA256
                    verification, backs up SaveDirs after checking free disk space, creates ledger.json.
      -AddTargets : Adds new original target files after -Init (verifying size/mtime match baseline).
      -Register   : Registers mod/loader files written to GameDir inside ledger.json.
      -Restore    : Dry-run by default! With -Apply, restores targets (verifying backup SHA256),
                    moves ONLY ledger files to quarantine/<timestamp>/, refuses if buildid changed
                    (unless -Force), and snapshots current saves before -RestoreSaves.
    Exit codes: 0=OK, 1=Error, 2=Policy Blocked, 3=State Mismatch (running/updating/buildid changed).
#>
[CmdletBinding()]
param(
    [switch]$Init,
    [switch]$AddTargets,
    [switch]$Register,
    [switch]$Restore,

    [string]$GameDir,
    [Parameter(Mandatory = $true)]
    [string]$BackupDir,

    [string[]]$TargetFiles = @(),
    [string[]]$SaveDirs = @(),
    [string[]]$Paths = @(),

    [switch]$Apply,
    [switch]$Force,
    [switch]$RestoreSaves,
    [switch]$OfficialOfflineModeConfirmed,
    [string]$OfficialOfflineSource
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$DefaultIgnoreRegex = '(?i)(^|\\)(Logs|Saved|CrashDumps)(\\|$)|\.log$|(^|\\)BepInEx\\(cache|config|interop)(\\|$)|(^|\\)ue4ss\\[^\\]+\.log$'

function Write-JsonOut {
    param([object]$Obj, [int]$Code)
    Write-Output ($Obj | ConvertTo-Json -Depth 10)
    exit $Code
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

function Normalize-RelPath {
    param([string]$Rel)
    return $Rel.Replace('/', '\').TrimStart('\')
}

function Test-GameRunning {
    param([string]$ResolvedGameDir)
    $prefix = $ResolvedGameDir.TrimEnd('\') + '\'
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    foreach ($p in $procs) {
        try {
            $exe = $p.MainModule.FileName
            if ($exe -and $exe.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $p.ProcessName
            }
        } catch {}
    }
    return $null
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

function Get-PrimaryExeFingerprint {
    param([string]$ResolvedGameDir)
    $exes = @(Get-ChildItem -LiteralPath $ResolvedGameDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch "UnityCrashHandler|Uninstall|CrashReport|start_protected_game" })
    if ($exes.Count -eq 0) { return $null }
    $main = $exes | Sort-Object Length -Descending | Select-Object -First 1
    return [PSCustomObject]@{
        fileName       = $main.Name
        size           = $main.Length
        productVersion = $main.VersionInfo.ProductVersion
        sha256         = (Get-FileHash -LiteralPath $main.FullName -Algorithm SHA256).Hash
    }
}

function Get-DirInventory {
    param([string]$ResolvedGameDir)
    $di = [System.IO.DirectoryInfo]::new($ResolvedGameDir)
    $prefixLen = $ResolvedGameDir.TrimEnd('\').Length + 1
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($f in $di.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories)) {
        $rel = $f.FullName.Substring($prefixLen)
        if ($rel -match $DefaultIgnoreRegex) { continue }
        $list.Add([PSCustomObject]@{
            path             = $rel
            size             = $f.Length
            lastWriteTimeUtc = $f.LastWriteTimeUtc.ToString("o")
        })
    }
    return @($list)
}

function Assert-FreeSpace {
    param([string]$TargetPath, [long]$BytesNeeded)
    if ($BytesNeeded -le 0) { return }
    $root = [System.IO.Path]::GetPathRoot((Resolve-Path -LiteralPath $TargetPath).Path)
    $free = $null
    try {
        $di = [System.IO.DriveInfo]::new($root)
        if ($di.IsReady) { $free = [long]$di.AvailableFreeSpace }
    } catch {}
    if ($null -eq $free) {
        $driveName = $root.TrimEnd('\').TrimEnd(':')
        $drive = Get-PSDrive -Name $driveName -ErrorAction SilentlyContinue
        if ($drive -and $null -ne $drive.Free) { $free = [long]$drive.Free }
    }
    if ($null -ne $free -and $free -lt ($BytesNeeded * 2)) {
        throw "Insufficient free disk space on $root (need >= $($BytesNeeded * 2) bytes, free $free bytes)."
    }
}

try {
    $manifestPath = Join-Path $BackupDir "manifest.json"
    $ledgerPath = Join-Path $BackupDir "ledger.json"

    if ($Init) {
        if (-not $GameDir -or -not (Test-Path -LiteralPath $GameDir -PathType Container)) {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Valid -GameDir is required for -Init." }) 1
        }
        $resolvedGame = (Resolve-Path -LiteralPath $GameDir).Path
        $running = Test-GameRunning -ResolvedGameDir $resolvedGame
        if ($running) {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; flag = "GAME_RUNNING"; error = "Game process '$running' is running. Close it first." }) 3
        }
        $steam = Get-SteamInfo -ResolvedGameDir $resolvedGame
        if ($steam -and $null -ne $steam.stateFlags -and $steam.stateFlags -ne 4) {
            Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; flag = "STEAM_UPDATING"; error = "Steam StateFlags=$($steam.stateFlags) (expected 4). Wait for update to finish." }) 3
        }

        if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null }
        $resolvedBackup = (Resolve-Path -LiteralPath $BackupDir).Path

        # Calculate required bytes for copy-on-touch targets + saves
        [long]$bytesToCopy = 0
        foreach ($tf in $TargetFiles) {
            $norm = Normalize-RelPath $tf
            $src = Join-Path $resolvedGame $norm
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "TargetFile not found: $norm" }
            $bytesToCopy += (Get-Item -LiteralPath $src).Length
        }
        foreach ($sd in $SaveDirs) {
            if (Test-Path -LiteralPath $sd) {
                $sdi = [System.IO.DirectoryInfo]::new((Resolve-Path -LiteralPath $sd).Path)
                foreach ($sf in $sdi.EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories)) { $bytesToCopy += $sf.Length }
            }
        }
        Assert-FreeSpace -TargetPath $resolvedBackup -BytesNeeded $bytesToCopy

        $inventory = @(Get-DirInventory -ResolvedGameDir $resolvedGame)
        $copiedTargets = [System.Collections.Generic.List[object]]::new()
        $origRoot = Join-Path $resolvedBackup "originals"

        foreach ($tf in $TargetFiles) {
            $norm = Normalize-RelPath $tf
            $src = Join-Path $resolvedGame $norm
            $dst = Join-Path $origRoot $norm
            $dstDir = Split-Path -Path $dst -Parent
            if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
            $origHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
            Copy-Item -LiteralPath $src -Destination $dst -Force
            $bakHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
            if ($origHash -ne $bakHash) { throw "Backup hash mismatch for $norm" }
            $copiedTargets.Add([PSCustomObject]@{
                path         = $norm
                sha256       = $origHash
                backupSha256 = $bakHash
            })
        }

        $saveBackups = [System.Collections.Generic.List[object]]::new()
        $savesRoot = Join-Path $resolvedBackup "saves"
        $idx = 0
        foreach ($sd in $SaveDirs) {
            if (Test-Path -LiteralPath $sd) {
                $idx++
                $resolvedSd = (Resolve-Path -LiteralPath $sd).Path
                $slotName = "save_$idx"
                $dstSave = Join-Path $savesRoot $slotName
                Copy-Item -LiteralPath $resolvedSd -Destination $dstSave -Recurse -Force
                $saveBackups.Add([PSCustomObject]@{
                    sourceDir  = $resolvedSd
                    backupName = $slotName
                })
            }
        }

        $manifest = [PSCustomObject]@{
            schemaVersion         = 1
            createdAtUtc          = (Get-Date).ToUniversalTime().ToString("o")
            gameDir               = $resolvedGame
            steamAppId            = if ($steam) { $steam.appId } else { $null }
            steamBuildId          = if ($steam) { $steam.buildId } else { $null }
            primaryExeFingerprint = Get-PrimaryExeFingerprint -ResolvedGameDir $resolvedGame
            officialOfflineMode   = [PSCustomObject]@{
                confirmed = [bool]$OfficialOfflineModeConfirmed
                source    = $OfficialOfflineSource
            }
            inventory             = @($inventory)
            targets               = @($copiedTargets)
            saveBackups           = @($saveBackups)
        }
        Write-Utf8NoBom -Path $manifestPath -Text ($manifest | ConvertTo-Json -Depth 10)

        $ledger = [PSCustomObject]@{
            schemaVersion = 1
            entries       = @()
        }
        Write-Utf8NoBom -Path $ledgerPath -Text ($ledger | ConvertTo-Json -Depth 10)

        Write-JsonOut ([PSCustomObject]@{
            schemaVersion    = 1
            ok               = $true
            mode             = "Init"
            backupDir        = $resolvedBackup
            inventoryCount   = $inventory.Count
            targetsBackedUp  = $copiedTargets.Count
            savesBackedUp    = $saveBackups.Count
            steamCloudNotice = "Remember to disable Steam Cloud temporarily before testing mods or restoring saves."
        }) 0
    }

    if (-not (Test-Path -LiteralPath $manifestPath)) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "manifest.json not found in $BackupDir. Run -Init first." }) 1
    }

    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $resolvedGame = $manifest.gameDir
    $resolvedBackup = (Resolve-Path -LiteralPath $BackupDir).Path

    $running = Test-GameRunning -ResolvedGameDir $resolvedGame
    if ($running) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; flag = "GAME_RUNNING"; error = "Game process '$running' is running." }) 3
    }
    $steamNow = Get-SteamInfo -ResolvedGameDir $resolvedGame
    if ($steamNow -and $null -ne $steamNow.stateFlags -and $steamNow.stateFlags -ne 4) {
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; flag = "STEAM_UPDATING"; error = "Steam StateFlags=$($steamNow.stateFlags)." }) 3
    }

    if ($AddTargets) {
        $invMap = @{}
        foreach ($item in @($manifest.inventory)) { $invMap[$item.path.ToLowerInvariant()] = $item }
        $existingTargets = [System.Collections.Generic.List[object]]::new()
        foreach ($t in @($manifest.targets)) { $existingTargets.Add($t) }

        $added = [System.Collections.Generic.List[string]]::new()
        $origRoot = Join-Path $resolvedBackup "originals"

        foreach ($tf in $TargetFiles) {
            $norm = Normalize-RelPath $tf
            $key = $norm.ToLowerInvariant()
            if (-not $invMap.ContainsKey($key)) {
                Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "File '$norm' was not in baseline inventory." }) 3
            }
            $src = Join-Path $resolvedGame $norm
            $fi = Get-Item -LiteralPath $src
            $inv = $invMap[$key]
            if ($fi.Length -ne $inv.size -or $fi.LastWriteTimeUtc.ToString("o") -ne $inv.lastWriteTimeUtc) {
                Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "File '$norm' already changed since -Init; refusing to back up modified file as pristine." }) 3
            }
            $dst = Join-Path $origRoot $norm
            $dstDir = Split-Path -Path $dst -Parent
            if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
            $origHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
            Copy-Item -LiteralPath $src -Destination $dst -Force
            $bakHash = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
            if ($origHash -ne $bakHash) { throw "Backup hash mismatch for $norm" }
            $existingTargets.Add([PSCustomObject]@{ path = $norm; sha256 = $origHash; backupSha256 = $bakHash })
            $added.Add($norm)
        }

        $manifest.targets = @($existingTargets)
        Write-Utf8NoBom -Path $manifestPath -Text ($manifest | ConvertTo-Json -Depth 10)
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $true; mode = "AddTargets"; addedTargets = @($added) }) 0
    }

    if ($Register) {
        $ledger = if (Test-Path -LiteralPath $ledgerPath) {
            Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
        } else {
            [PSCustomObject]@{ schemaVersion = 1; entries = @() }
        }
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $entries = [System.Collections.Generic.List[string]]::new()
        foreach ($e in @($ledger.entries)) {
            if ($set.Add($e)) { $entries.Add($e) }
        }
        foreach ($p in $Paths) {
            $norm = Normalize-RelPath $p
            if ($set.Add($norm)) { $entries.Add($norm) }
        }
        $newLedger = [PSCustomObject]@{ schemaVersion = 1; entries = @($entries) }
        Write-Utf8NoBom -Path $ledgerPath -Text ($newLedger | ConvertTo-Json -Depth 10)
        Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $true; mode = "Register"; totalLedgerEntries = $entries.Count }) 0
    }

    if ($Restore) {
        # Refuse if Steam buildid or primary exe changed (unless -Force)
        $gameUpdated = $false
        if ($manifest.steamBuildId -and $steamNow -and $steamNow.buildId -and ($manifest.steamBuildId -ne $steamNow.buildId)) {
            $gameUpdated = $true
        } elseif (-not $manifest.steamBuildId -and $manifest.primaryExeFingerprint) {
            $nowFp = Get-PrimaryExeFingerprint -ResolvedGameDir $resolvedGame
            if ($nowFp -and ($nowFp.sha256 -ne $manifest.primaryExeFingerprint.sha256)) { $gameUpdated = $true }
        }

        if ($gameUpdated -and -not $Force) {
            Write-JsonOut ([PSCustomObject]@{
                schemaVersion = 1
                ok            = $false
                flag          = "GAME_UPDATED"
                error         = "Game updated since -Init. Refusing to overwrite newer game files with old backups. Quarantine ledger files and run Steam Verify Integrity instead (or pass -Force)."
            }) 3
        }

        $ledger = if (Test-Path -LiteralPath $ledgerPath) {
            Get-Content -LiteralPath $ledgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
        } else {
            [PSCustomObject]@{ schemaVersion = 1; entries = @() }
        }

        $ledgerSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($e in @($ledger.entries)) { [void]$ledgerSet.Add((Normalize-RelPath $e)) }

        $invMap = @{}
        foreach ($item in @($manifest.inventory)) { $invMap[$item.path.ToLowerInvariant()] = $item }
        $targetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in @($manifest.targets)) { [void]$targetSet.Add((Normalize-RelPath $t.path)) }

        $nowInv = @(Get-DirInventory -ResolvedGameDir $resolvedGame)
        $untrackedAdded = [System.Collections.Generic.List[string]]::new()
        $untrackedModified = [System.Collections.Generic.List[string]]::new()

        foreach ($nf in $nowInv) {
            $k = $nf.path.ToLowerInvariant()
            if (-not $invMap.ContainsKey($k)) {
                if (-not $ledgerSet.Contains($nf.path)) { $untrackedAdded.Add($nf.path) }
            } else {
                $base = $invMap[$k]
                if (($nf.size -ne $base.size -or $nf.lastWriteTimeUtc -ne $base.lastWriteTimeUtc) -and (-not $targetSet.Contains($nf.path))) {
                    $untrackedModified.Add($nf.path)
                }
            }
        }

        $plannedTargets = @($manifest.targets | ForEach-Object { $_.path })
        $plannedQuarantine = @($ledger.entries | Where-Object { Test-Path -LiteralPath (Join-Path $resolvedGame (Normalize-RelPath $_)) })

        if (-not $Apply) {
            Write-JsonOut ([PSCustomObject]@{
                schemaVersion     = 1
                ok                = $true
                mode              = "RestoreDryRun"
                targetsToRestore  = @($plannedTargets)
                ledgerToQuarantine = @($plannedQuarantine)
                untrackedAdded    = @($untrackedAdded)
                untrackedModified = @($untrackedModified)
                restoreSaves      = [bool]$RestoreSaves
                advice            = if ($untrackedModified.Count -gt 0) { "Untracked modified files detected; run Steam Verify Integrity after restore." } else { "Pass -Apply to execute." }
            }) 0
        }

        $ts = Get-Date -Format "yyyyMMdd-HHmmss"
        $quarantineRoot = Join-Path $resolvedBackup "quarantine\$ts"
        $origRoot = Join-Path $resolvedBackup "originals"

        # 1. Restore backed-up targets (verifying backup SHA256 first)
        $restoredTargets = [System.Collections.Generic.List[string]]::new()
        foreach ($t in @($manifest.targets)) {
            $norm = Normalize-RelPath $t.path
            $bak = Join-Path $origRoot $norm
            $dst = Join-Path $resolvedGame $norm
            $bakHash = (Get-FileHash -LiteralPath $bak -Algorithm SHA256).Hash
            if ($bakHash -ne $t.backupSha256) { throw "Backup integrity check failed for $norm" }
            $dstDir = Split-Path -Path $dst -Parent
            if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
            Copy-Item -LiteralPath $bak -Destination $dst -Force
            $restoredTargets.Add($norm)
        }

        # 2. Move ONLY ledger files to quarantine (never blind Remove-Item)
        $quarantined = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in @($ledger.entries)) {
            $norm = Normalize-RelPath $entry
            $src = Join-Path $resolvedGame $norm
            if (Test-Path -LiteralPath $src) {
                $qDst = Join-Path $quarantineRoot "ledger\$norm"
                $qDir = Split-Path -Path $qDst -Parent
                if (-not (Test-Path -LiteralPath $qDir)) { New-Item -ItemType Directory -Force -Path $qDir | Out-Null }
                Move-Item -LiteralPath $src -Destination $qDst -Force
                $quarantined.Add($norm)
            }
        }

        # 3. Optional Save Restore (snapshots current saves first!)
        $restoredSaves = [System.Collections.Generic.List[string]]::new()
        if ($RestoreSaves) {
            $savesRoot = Join-Path $resolvedBackup "saves"
            foreach ($sb in @($manifest.saveBackups)) {
                $srcBak = Join-Path $savesRoot $sb.backupName
                if (Test-Path -LiteralPath $srcBak) {
                    if (Test-Path -LiteralPath $sb.sourceDir) {
                        $preSnap = Join-Path $quarantineRoot "pre-restore-saves\$($sb.backupName)"
                        New-Item -ItemType Directory -Force -Path (Split-Path -Path $preSnap -Parent) | Out-Null
                        Copy-Item -LiteralPath $sb.sourceDir -Destination $preSnap -Recurse -Force
                    }
                    Copy-Item -LiteralPath "$srcBak\*" -Destination $sb.sourceDir -Recurse -Force
                    $restoredSaves.Add($sb.sourceDir)
                }
            }
        }

        Write-JsonOut ([PSCustomObject]@{
            schemaVersion     = 1
            ok                = $true
            mode              = "RestoreApplied"
            quarantineDir     = $quarantineRoot
            restoredTargets   = @($restoredTargets)
            quarantinedLedger = @($quarantined)
            restoredSaves     = @($restoredSaves)
            untrackedAdded    = @($untrackedAdded)
            untrackedModified = @($untrackedModified)
            steamCloudNotice  = if ($RestoreSaves) { "Current saves were snapshotted to quarantine before restore. Check Steam Cloud sync." } else { $null }
        }) 0
    }

    Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = "Specify one mode: -Init, -AddTargets, -Register, or -Restore." }) 1
} catch {
    Write-JsonOut ([PSCustomObject]@{ schemaVersion = 1; ok = $false; error = $_.Exception.Message }) 1
}
