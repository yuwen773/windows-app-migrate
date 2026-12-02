#requires -Version 5.1
<#
.SYNOPSIS
    Read-only 4-signal ownership attribution & full coupling auditor for Windows 10/11
    applications (both flat/root-installed apps and subfolder-installed apps).
    Modifies ZERO files, registry keys, shortcuts, or packages.
#>
param(
    [string]$TargetExe,
    [string]$SourceDir,
    [string]$AppKeyword,
    [string]$ManifestPath,
    [switch]$SkipRegistryScan,
    [switch]$SkipHandleScan,
    [string]$JsonOut
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'app-common.ps1')

if (-not $TargetExe -and -not $SourceDir) {
    Write-Host "Usage: app-audit.ps1 -TargetExe <path-to-exe> [-AppKeyword <name>] [-ManifestPath <xml>] [-SkipRegistryScan] [-JsonOut <file>]" -ForegroundColor Yellow
    Write-Host "   or: app-audit.ps1 -SourceDir <dir> -AppKeyword <name>" -ForegroundColor Yellow
    exit 0
}

if ($TargetExe) {
    if (-not (Test-Path -LiteralPath $TargetExe -PathType Leaf)) {
        throw "TargetExe not found: $TargetExe"
    }
    $exeItem = Get-Item -LiteralPath $TargetExe -Force
    if (-not $SourceDir) { $SourceDir = $exeItem.DirectoryName }
    if (-not $AppKeyword) { $AppKeyword = [System.IO.Path]::GetFileNameWithoutExtension($exeItem.Name) }
} else {
    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
        throw "SourceDir not found: $SourceDir"
    }
    if (-not $AppKeyword) { $AppKeyword = Split-Path -Leaf ($SourceDir.TrimEnd('\')) }
}

$srcNorm    = $SourceDir.TrimEnd('\')
$escapedSrc = [regex]::Escape($srcNorm)
$kwEsc      = [regex]::Escape($AppKeyword)
$isAdmin    = Test-IsAdmin

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Windows App Migrate - Read-Only Attribution & Coupling Audit" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " IS_ADMIN   : $isAdmin"
Write-Host " SOURCE_DIR : $srcNorm"
Write-Host " TARGET_EXE : $(if ($TargetExe) { $TargetExe } else { '<directory mode>' })"
Write-Host " KEYWORD    : $AppKeyword"

# ------------------------------------------------------------------
# 1. LAYOUT & 4-SIGNAL OWNERSHIP ATTRIBUTION
# ------------------------------------------------------------------
$topItems = @(Get-ChildItem -LiteralPath $srcNorm -Force -ErrorAction SilentlyContinue)
$topDirs  = @($topItems | Where-Object { $_.PSIsContainer })
$topFiles = @($topItems | Where-Object { -not $_.PSIsContainer })

# Auto-detect manifest if not provided
if (-not $ManifestPath) {
    $candXml = Join-Path $srcNorm 'Uninstall.xml'
    if (Test-Path -LiteralPath $candXml -PathType Leaf) { $ManifestPath = $candXml }
}

$manifestTopSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$manifestOutside = @()
if ($ManifestPath -and (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
    try {
        [xml]$doc = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8
        $nodes = @($doc.SelectNodes('//*[@path]'))
        foreach ($n in $nodes) {
            $p = [string]$n.GetAttribute('path')
            if ($p -match "(?i)^${escapedSrc}\\([^\\]+)") {
                [void]$manifestTopSet.Add($Matches[1])
            } elseif ($p -and $p -notmatch "(?i)^${escapedSrc}$") {
                $manifestOutside += $p
            }
        }
        [void]$manifestTopSet.Add((Split-Path -Leaf $ManifestPath))
        Write-Host "[SIGNAL 1 - MANIFEST] Parsed $ManifestPath -> $($manifestTopSet.Count) top-level item(s)" -ForegroundColor Green
    } catch {
        Write-Host "[SIGNAL 1 - MANIFEST] Could not parse XML ($ManifestPath): $($_.Exception.Message)" -ForegroundColor Yellow
    }
} else {
    Write-Host "[SIGNAL 1 - MANIFEST] No Uninstall.xml found in $srcNorm" -ForegroundColor DarkGray
}

# Signal 2 & 3: Target EXE Authenticode Signer + Install Timestamp Cluster
$targetSigner = $null
$targetTimestamp = $null
if ($TargetExe) {
    $tSig = Get-AuthenticodeSignature -LiteralPath $TargetExe -ErrorAction SilentlyContinue
    if ($tSig -and $tSig.SignerCertificate) {
        $targetSigner = ($tSig.SignerCertificate.Subject -split ',')[0].Trim()
    }
    $targetTimestamp = (Get-Item -LiteralPath $TargetExe -Force).LastWriteTime
    Write-Host ("[SIGNAL 2 - SIGNER] Target signer: " + $(if ($targetSigner) { $targetSigner } else { '<unsigned>' })) -ForegroundColor Cyan
    Write-Host ("[SIGNAL 3 - TIME]   Target LastWriteTime: " + $targetTimestamp.ToString('yyyy-MM-dd HH:mm:ss')) -ForegroundColor Cyan
}

# Classify top-level items with confidence scores
$attributedFiles = @()
$attributedDirs  = @()
$ambiguousItems  = @()
$protectedNeighbors = @()

foreach ($item in $topItems) {
    $reasons = @()
    $score = 0
    if ($manifestTopSet.Contains($item.Name)) { $score += 100; $reasons += 'Manifest' }
    if ($TargetExe -and [string]::Equals($item.FullName, $TargetExe, [System.StringComparison]::OrdinalIgnoreCase)) {
        $score += 100; $reasons += 'TargetExe'
    }
    if (-not $item.PSIsContainer -and $item.Extension -in @('.exe', '.dll')) {
        if ($targetSigner) {
            $sig = Get-AuthenticodeSignature -LiteralPath $item.FullName -ErrorAction SilentlyContinue
            $sn = if ($sig -and $sig.SignerCertificate) { ($sig.SignerCertificate.Subject -split ',')[0].Trim() } else { '' }
            if ($sn -and [string]::Equals($sn, $targetSigner, [System.StringComparison]::OrdinalIgnoreCase)) {
                $score += 60; $reasons += 'SameSigner'
            }
        }
        if ($targetTimestamp) {
            $deltaSec = [Math]::Abs(($item.LastWriteTime - $targetTimestamp).TotalSeconds)
            if ($deltaSec -le 120) { $score += 40; $reasons += "TimeCluster(${deltaSec}s)" }
        }
    } elseif ($item.PSIsContainer -and $targetTimestamp) {
        $deltaSec = [Math]::Abs(($item.LastWriteTime - $targetTimestamp).TotalSeconds)
        if ($deltaSec -le 180 -and $item.Name -match '(?i)^(versions|extension|resources|locales|bin|lib|plugins)$') {
            $score += 50; $reasons += 'RuntimeDir+TimeCluster'
        }
    }

    $rec = [PSCustomObject]@{
        Name    = $item.Name
        Type    = if ($item.PSIsContainer) { 'Dir' } else { 'File' }
        Score   = $score
        Reasons = ($reasons -join '+')
    }

    if ($score -ge 60) {
        if ($item.PSIsContainer) { $attributedDirs += $rec } else { $attributedFiles += $rec }
    } elseif ($score -ge 30) {
        $ambiguousItems += $rec
    } else {
        $protectedNeighbors += $rec
    }
}

$siblingAppSignals = @($protectedNeighbors | Where-Object {
    $_.Type -eq 'Dir' -or $_.Name -match '(?i)\.(exe|msi|com|bat|cmd|lnk)$'
})
$isFlatInstall = ($siblingAppSignals.Count -gt 0 -and ($attributedFiles.Count -gt 0 -or $manifestTopSet.Count -gt 0))
Write-Host ("`n[LAYOUT] Flat/Shared Parent Detected = $isFlatInstall | TotalTop=$($topItems.Count)") -ForegroundColor Yellow
Write-Host ("  Attributed Files    : $($attributedFiles.Count)") -ForegroundColor Green
Write-Host ("  Attributed Dirs     : $($attributedDirs.Count) ($(($attributedDirs.Name) -join ', '))") -ForegroundColor Green
Write-Host ("  Ambiguous (Review)  : $($ambiguousItems.Count) ($(($ambiguousItems.Name) -join ', '))") -ForegroundColor Yellow
Write-Host ("  Protected Neighbors : $($protectedNeighbors.Count) (SiblingAppSignals=$($siblingAppSignals.Count))") -ForegroundColor Cyan

# ------------------------------------------------------------------
# 2. PROCESSES & OS HANDLE LOCKS (rstrtmgr.dll)
# ------------------------------------------------------------------
$selfPid = $PID
$runningProcs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.ProcessId -ne $selfPid -and $_.ExecutablePath -and (
        $_.ExecutablePath -match "(?i)^${escapedSrc}\\" -and (
            (-not $isFlatInstall) -or
            ($_.Name -match "(?i)$kwEsc") -or
            ($attributedFiles.Name -contains $_.Name)
        )
    )
} | Select-Object Name, ProcessId, ExecutablePath)

Write-Host "`n--- PROCESSES & FILE HANDLES ---" -ForegroundColor Cyan
Write-Host ("  Running target procs : " + $runningProcs.Count)
foreach ($rp in $runningProcs) { Write-Host ("    - $($rp.Name) (PID $($rp.ProcessId)): $($rp.ExecutablePath)") -ForegroundColor Red }

$lockers = @()
if (-not $SkipHandleScan) {
    $probePaths = @($attributedFiles | ForEach-Object { Join-Path $srcNorm $_.Name })
    foreach ($ad in $attributedDirs) {
        $subBins = @(Get-ChildItem -LiteralPath (Join-Path $srcNorm $ad.Name) -File -Depth 1 -Include '*.dll','*.exe','*.appx' -ErrorAction SilentlyContinue | Select-Object -First 25 -ExpandProperty FullName)
        $probePaths += $subBins
    }
    $lockers = @(Find-FileLockers -FilePaths $probePaths)
    Write-Host ("  Handle lockers       : " + $(if ($lockers.Count -gt 0) { $lockers -join ', ' } else { "0 (checked $($probePaths.Count) files)" })) -ForegroundColor $(if ($lockers.Count -gt 0) { 'Red' } else { 'Green' })
}

# ------------------------------------------------------------------
# 3. COUPLING AUDIT (UNINSTALL, RUN, CLASSES, LNK, APPX, FIREWALL, SERVICES, TASKS)
# ------------------------------------------------------------------
$uninstHits = @()
$runHits    = @()
$classHits  = @()
$lnkHits    = @()
$appxHits   = @()
$fwHits     = @()
$svcHits    = @()
$taskHits   = @()

if (-not $SkipRegistryScan) {
    Write-Host "`n--- REGISTRY, SHORTCUTS, APPX, FIREWALL, SERVICES ---" -ForegroundColor Cyan

    # Uninstall keys
    foreach ($rp in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )) {
        Get-ItemProperty $rp -ErrorAction SilentlyContinue | Where-Object {
            ($_.DisplayName -match "(?i)$kwEsc") -or
            ($_.InstallLocation -match "(?i)^`"?${escapedSrc}(?:\\|`"?$)") -or
            ($_.UninstallString -match "(?i)${escapedSrc}\\(?:uninst|$kwEsc)")
        } | ForEach-Object {
            $uninstHits += [PSCustomObject]@{
                Key             = $_.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
                DisplayName     = $_.DisplayName
                DisplayVersion  = $_.DisplayVersion
                InstallLocation = $_.InstallLocation
                UninstallString = $_.UninstallString
                DisplayIcon     = $_.DisplayIcon
            }
        }
    }
    Write-Host ("  Uninstall entries    : " + $uninstHits.Count)
    foreach ($u in $uninstHits) {
        Write-Host ("    - [$($u.DisplayName) $($u.DisplayVersion)] $($u.Key)")
        Write-Host ("      UninstallString=$($u.UninstallString) | DisplayIcon=$($u.DisplayIcon)")
        if ($isFlatInstall -and $u.UninstallString -match "(?i)${escapedSrc}\\[^\\]+\.exe") {
            Write-Host "      [HAZARD] Root-installed uninstaller detected! Do NOT run blindly (RMDir /r risk against sibling apps)." -ForegroundColor Red
        }
    }

    # Run / RunOnce
    foreach ($rk in @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )) {
        if (Test-Path $rk) {
            $props = Get-ItemProperty $rk -ErrorAction SilentlyContinue
            $props.PSObject.Properties | Where-Object {
                $_.Name -notmatch '^PS' -and ([string]$_.Value -match "(?i)${escapedSrc}\\" -and ([string]$_.Value -match "(?i)$kwEsc" -or -not $isFlatInstall))
            } | ForEach-Object {
                $runHits += [PSCustomObject]@{ Key = $rk; Name = $_.Name; Value = [string]$_.Value }
            }
        }
    }
    Write-Host ("  Startup Run entries  : " + $runHits.Count)

    # Fast reg.exe query in HKCU\Software\Classes for paths under SourceDir
    $searchTargets = New-Object 'System.Collections.Generic.List[string]'
    if ($TargetExe) { $searchTargets.Add($TargetExe) }
    foreach ($ad in $attributedDirs) { $searchTargets.Add((Join-Path $srcNorm $ad.Name)) }
    if (-not $isFlatInstall) { $searchTargets.Add($srcNorm) }
    foreach ($pat in ($searchTargets | Select-Object -Unique)) {
        $rawOut = @(& reg.exe query 'HKCU\Software\Classes' /s /f $pat /d 2>$null)
        foreach ($line in $rawOut) {
            if ($line -match '^HKEY_') { $classHits += $line.Trim() }
        }
    }
    $classHits = @($classHits | Select-Object -Unique)
    Write-Host ("  HKCU Classes hits    : " + $classHits.Count)
    foreach ($ch in ($classHits | Select-Object -First 10)) { Write-Host ("    - $ch") }

    # Shortcuts (.lnk)
    $shell = New-Object -ComObject WScript.Shell
    foreach ($lr in (Get-CommonShortcutRoots)) {
        Get-ChildItem -LiteralPath $lr -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $sc = $shell.CreateShortcut($_.FullName)
                $matchTarget = if ($TargetExe) {
                    [string]::Equals($sc.TargetPath, $TargetExe, [System.StringComparison]::OrdinalIgnoreCase)
                } else {
                    $sc.TargetPath -match "(?i)^${escapedSrc}\\"
                }
                if ($matchTarget) {
                    $lnkHits += [PSCustomObject]@{
                        Path       = $_.FullName
                        TargetPath = $sc.TargetPath
                        WorkDir    = $sc.WorkingDirectory
                        Icon       = $sc.IconLocation
                    }
                }
            } catch {}
        }
    }
    Write-Host ("  Shortcuts (.lnk)     : " + $lnkHits.Count)
    foreach ($lk in $lnkHits) { Write-Host ("    - $($lk.Path) -> $($lk.TargetPath)") }

    # Win11 Sparse Appx Packages
    $extHits = @(& reg.exe query 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel\StateRepository\Cache\PackageExternalLocation' /s /f $srcNorm /d 2>$null)
    $extPaths = @($extHits | Where-Object { $_ -match '^\s+Path\s+REG_SZ\s+(.+)$' } | ForEach-Object { $Matches[1].Trim() })
    foreach ($ep in $extPaths) {
        if (-not $isFlatInstall -or ($attributedDirs | Where-Object { $ep -match "(?i)^${escapedSrc}\\$([regex]::Escape($_.Name))(\\|$)" })) {
            $appxHits += [PSCustomObject]@{ ExternalLocation = $ep }
        }
    }
    $namedPkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "(?i)$kwEsc" })
    Write-Host ("  Win11 Sparse Appx    : ExternalLocationHits=$($appxHits.Count) | NamedPackages=$($namedPkgs.Count)")
    foreach ($ah in $appxHits) { Write-Host ("    - ExternalLocation: $($ah.ExternalLocation)") -ForegroundColor Magenta }
    foreach ($np in $namedPkgs) { Write-Host ("    - Package: $($np.PackageFullName) (Status=$($np.Status))") -ForegroundColor Magenta }

    # Windows Firewall rules (capture $prog outside inner pipelines to avoid $_ shadowing)
    $attrFileFullPaths = @($attributedFiles | ForEach-Object { Join-Path $srcNorm $_.Name })
    $attrDirPrefixes   = @($attributedDirs  | ForEach-Object { (Join-Path $srcNorm $_.Name) + '\' })
    Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue | ForEach-Object {
        $flt = $_
        $prog = [string]$flt.Program
        if (-not $prog -or $prog -notmatch "(?i)^${escapedSrc}\\") { return }
        $matched = (-not $isFlatInstall)
        if (-not $matched) {
            foreach ($fp in $attrFileFullPaths) {
                if ([string]::Equals($fp, $prog, [System.StringComparison]::OrdinalIgnoreCase)) { $matched = $true; break }
            }
        }
        if (-not $matched) {
            foreach ($dp in $attrDirPrefixes) {
                if ($prog.StartsWith($dp, [System.StringComparison]::OrdinalIgnoreCase)) { $matched = $true; break }
            }
        }
        if ($matched) {
            $r = Get-NetFirewallRule -AssociatedNetFirewallApplicationFilter $flt -ErrorAction SilentlyContinue
            if ($r) {
                $fwHits += [PSCustomObject]@{ RuleName = $r.Name; DisplayName = $r.DisplayName; Program = $prog }
            }
        }
    }
    Write-Host ("  Firewall rules       : " + $fwHits.Count)

    # Services & Scheduled Tasks (Tier 3 check)
    $svcHits = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object {
        $_.PathName -and $_.PathName -match "(?i)${escapedSrc}\\" -and (-not $isFlatInstall -or $_.PathName -match "(?i)$kwEsc")
    } | Select-Object Name, State, StartMode, PathName)
    $taskHits = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
        $exec = ($_.Actions.Execute -join ' ')
        $exec -match "(?i)${escapedSrc}\\" -and (-not $isFlatInstall -or $exec -match "(?i)$kwEsc")
    } | Select-Object TaskName, TaskPath, State)
    Write-Host ("  Windows Services     : " + $svcHits.Count + " | Scheduled Tasks : " + $taskHits.Count)
}

# ------------------------------------------------------------------
# 4. TIER CLASSIFICATION
# ------------------------------------------------------------------
$tier = 'Tier 1 (Portable / Low-Coupling)'
$tierReason = 'No Windows services, Appx sparse packages, or deep machine-wide hooks detected.'
if ($svcHits.Count -gt 0 -or $srcNorm -match '(?i)\\(Windows|System32|Program Files\\WindowsApps)') {
    $tier = 'Tier 3 (Hard Refuse - Service/System Coupled)'
    $tierReason = "Detected $($svcHits.Count) Windows service(s) or protected OS path. Use official uninstall + reinstall."
} elseif ($appxHits.Count -gt 0 -or $classHits.Count -gt 0 -or $uninstHits.Count -gt 0) {
    $tier = 'Tier 2 (Standard/Modern GUI - Full Pointer Remapping or Quarantine+Reinstall)'
    $tierReason = "Detected Uninstall=$($uninstHits.Count), HKCU Classes=$($classHits.Count), SparseAppx=$($appxHits.Count), Shortcuts=$($lnkHits.Count), Firewall=$($fwHits.Count)."
}

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host " RECOMMENDED TIER : $tier" -ForegroundColor Yellow
Write-Host " RATIONALE        : $tierReason"
Write-Host "============================================================" -ForegroundColor Cyan

if ($JsonOut) {
    $report = [PSCustomObject]@{
        SourceDir          = $srcNorm
        TargetExe          = $TargetExe
        Keyword            = $AppKeyword
        IsAdmin            = $isAdmin
        IsFlatInstall      = $isFlatInstall
        ManifestPath       = $ManifestPath
        AttributedFiles    = $attributedFiles
        AttributedDirs     = $attributedDirs
        AmbiguousItems     = $ambiguousItems
        ProtectedNeighbors = $protectedNeighbors
        RunningProcesses   = $runningProcs
        HandleLockers      = $lockers
        UninstallEntries   = $uninstHits
        StartupRunEntries  = $runHits
        HkcuClasses        = $classHits
        Shortcuts          = $lnkHits
        SparseAppx         = $appxHits
        FirewallRules      = $fwHits
        Services           = $svcHits
        ScheduledTasks     = $taskHits
        Tier               = $tier
        TierReason         = $tierReason
    }
    Write-Utf8NoBom -Path $JsonOut -Text ($report | ConvertTo-Json -Depth 5)
    Write-Host "[SAVED] JSON report written to: $JsonOut" -ForegroundColor Green
}
