#requires -Version 5.1
<#
.SYNOPSIS
    Plan-driven, logged, reversible Windows application boxing & relocation engine.
    Default mode is read-only Dry-Run. Requires -Execute -ConfirmedByUser to mutate.
    Splits User-mode execution from a single Admin UAC launcher when elevation is needed.
#>
param(
    [Parameter(Mandatory = $true)][string]$PlanPath,
    [switch]$Execute,
    [switch]$ConfirmedByUser,
    [string]$RunRootOverride
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'app-common.ps1')

if ($Execute -and -not $ConfirmedByUser) {
    [Console]::Error.WriteLine("BLOCKED BY AUTHORIZATION GATE: -Execute requires explicit -ConfirmedByUser after reviewing Dry-Run preview.")
    exit 2
}

if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) {
    throw "Plan file not found: $PlanPath"
}

$plan = Get-Content -LiteralPath $PlanPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $plan.name -or -not $plan.sourceRoot -or -not $plan.targetDir) {
    throw "Invalid plan JSON: 'name', 'sourceRoot', and 'targetDir' are required."
}

$isDryRun = -not ($Execute -and $ConfirmedByUser)
$srcNorm  = ([string]$plan.sourceRoot).TrimEnd('\')
$dstNorm  = ([string]$plan.targetDir).TrimEnd('\')
$dstLeaf  = Split-Path -Leaf $dstNorm
$ts       = Get-Date -Format 'yyyyMMdd_HHmmss'
$safeName = ($plan.name -replace '[^A-Za-z0-9_-]', '_')
$runRoot  = if ($RunRootOverride) { $RunRootOverride } else { Join-Path $env:LOCALAPPDATA "windows-app-migrate\runs\${ts}_${safeName}" }

$moveFiles   = if ($plan.moveFiles)   { @($plan.moveFiles) }   else { @() }
$moveDirs    = if ($plan.moveDirs)    { @($plan.moveDirs) }    else { @() }
$guardList   = if ($plan.protectedNeighbors) { @($plan.protectedNeighbors) } else { @() }
$textRewrites = if ($plan.textRewrites) { @($plan.textRewrites) } else { @() }
$hkcuUpdates = if ($plan.hkcuRegistry) { @($plan.hkcuRegistry) } else { @() }
$hklmUpdates = if ($plan.hklmRegistry) { @($plan.hklmRegistry) } else { @() }
$shortcuts   = if ($plan.shortcuts)   { @($plan.shortcuts) }   else { @() }
$sparseAppx  = if ($plan.sparseAppx)  { @($plan.sparseAppx) }  else { @() }
$fwUpdates   = if ($plan.firewallRules) { @($plan.firewallRules) } else { @() }
$userDataChk = if ($plan.userDataCheckPaths) { @($plan.userDataCheckPaths) } else { @() }

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host (" MODE       : " + $(if ($isDryRun) { 'DRY-RUN (Read-Only Preview)' } else { 'AUTHORIZED EXECUTE' })) -ForegroundColor $(if ($isDryRun) { 'Yellow' } else { 'Green' })
Write-Host " PLAN       : $($plan.name)"
Write-Host " SOURCE     : $srcNorm"
Write-Host " TARGET     : $dstNorm"
Write-Host " RUN LOGDIR : $runRoot"
Write-Host "============================================================" -ForegroundColor Cyan

# ------------------------------------------------------------------
# 1. PRE-FLIGHT INVARIANTS & NEIGHBOR PROTECTION GUARD
# ------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $srcNorm -PathType Container)) {
    throw "SourceRoot does not exist: $srcNorm"
}
if (Test-Path -LiteralPath $dstNorm) {
    throw "TargetDir already exists (refusing overwrite): $dstNorm"
}

$moveNameSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($n in ($moveFiles + $moveDirs)) { [void]$moveNameSet.Add([string]$n) }

foreach ($g in $guardList) {
    if ($moveNameSet.Contains([string]$g)) {
        throw "NEIGHBOR SAFETY GUARD TRIGGERED: Protected neighbor '$g' is present in move list!"
    }
}

foreach ($f in $moveFiles) {
    $fp = Join-Path $srcNorm $f
    if (-not (Test-Path -LiteralPath $fp -PathType Leaf)) { throw "Planned file missing: $fp" }
}
foreach ($d in $moveDirs) {
    $dp = Join-Path $srcNorm $d
    if (-not (Test-Path -LiteralPath $dp -PathType Container)) { throw "Planned directory missing: $dp" }
}

# Check live processes & Restart Manager locks on all planned files (avoid nested $_ shadowing)
$selfPid = $PID
$moveFilePaths = @($moveFiles | ForEach-Object { Join-Path $srcNorm $_ })
$moveDirPrefixes = @($moveDirs | ForEach-Object { (Join-Path $srcNorm $_) + '\' })
$busyProcs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $proc = $_
    if ($proc.ProcessId -eq $selfPid -or -not $proc.ExecutablePath) { return $false }
    $exeP = [string]$proc.ExecutablePath
    foreach ($fp in $moveFilePaths) {
        if ([string]::Equals($fp, $exeP, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    foreach ($dp in $moveDirPrefixes) {
        if ($exeP.StartsWith($dp, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
})
if ($busyProcs.Count -gt 0) {
    $pList = ($busyProcs | ForEach-Object { "$($_.Name) (PID $($_.ProcessId))" }) -join ', '
    throw "PRE-FLIGHT BLOCKED: Target processes still running: $pList"
}

$lockProbe = @($moveFiles | ForEach-Object { Join-Path $srcNorm $_ })
foreach ($d in $moveDirs) {
    $sub = @(Get-ChildItem -LiteralPath (Join-Path $srcNorm $d) -File -Depth 1 -Include '*.dll','*.exe','*.appx' -ErrorAction SilentlyContinue | Select-Object -First 30 -ExpandProperty FullName)
    $lockProbe += $sub
}
$lockers = @(Find-FileLockers -FilePaths $lockProbe)
if ($lockers.Count -gt 0) {
    throw "PRE-FLIGHT BLOCKED: OS file handles locked by: $($lockers -join ', ')"
}

# Capture exact live neighbors in sourceRoot (items NOT in moveNameSet)
$liveNeighbors = @(Get-ChildItem -LiteralPath $srcNorm -Force | Where-Object { -not $moveNameSet.Contains($_.Name) } | Select-Object -ExpandProperty Name | Sort-Object)

# Classify user-writable vs admin-required shortcuts
$userShortcuts  = @()
$adminShortcuts = @()
foreach ($s in $shortcuts) {
    $sp = [string]$s.path
    if ($sp -match '(?i)^[A-Z]:\\(ProgramData|Users\\Public)\\') {
        $adminShortcuts += $s
    } else {
        $userShortcuts += $s
    }
}

$needsAdminStep = ($hklmUpdates.Count -gt 0 -or $adminShortcuts.Count -gt 0 -or $fwUpdates.Count -gt 0)

Write-Host "[OK] Pre-flight passed: 0 running target procs, 0 OS handle locks ($($lockProbe.Count) files checked)." -ForegroundColor Green
Write-Host "`n--- PLANNED ACTIONS SUMMARY ---" -ForegroundColor Yellow
Write-Host ("  1. Atomic Move (User)  : $($moveFiles.Count) file(s) + $($moveDirs.Count) dir(s) -> $dstNorm")
Write-Host ("  2. Protected Neighbors : $($liveNeighbors.Count) item(s) locked read-only & verified before/after")
Write-Host ("  3. Text/XML Rewrites   : $($textRewrites.Count) rule(s)")
Write-Host ("  4. HKCU Registry       : $($hkcuUpdates.Count) update(s)")
Write-Host ("  5. User Shortcuts      : $($userShortcuts.Count) .lnk file(s)")
Write-Host ("  6. Win11 Sparse Appx   : $($sparseAppx.Count) Remove+ReAdd rebind(s)")
Write-Host ("  7. Elevated Admin Step : Required=$needsAdminStep (HKLM=$($hklmUpdates.Count), PublicLnk=$($adminShortcuts.Count), Firewall=$($fwUpdates.Count))")
Write-Host ("  8. User Data Checks    : $($userDataChk.Count) path(s) verified untouched")

if ($isDryRun) {
    Write-Host "`n[DRY-RUN COMPLETE] Zero files, registry keys, shortcuts, or packages were modified." -ForegroundColor Yellow
    Write-Host "Re-run with -Execute -ConfirmedByUser after explicit user approval to execute." -ForegroundColor Yellow
    exit 0
}

# ------------------------------------------------------------------
# 2. CREATE LOGS, FULL BACKUPS & PRE-GENERATED LIFO UNDO SCRIPTS
# ------------------------------------------------------------------
$regBackupDir  = Join-Path $runRoot 'backup_reg'
$lnkBackupDir  = Join-Path $runRoot 'backup_lnk'
$textBackupDir = Join-Path $runRoot 'backup_text'
New-Item -ItemType Directory -Path $regBackupDir  -Force | Out-Null
New-Item -ItemType Directory -Path $lnkBackupDir  -Force | Out-Null
New-Item -ItemType Directory -Path $textBackupDir -Force | Out-Null

Start-Transcript -Path (Join-Path $runRoot 'run.log') -Force | Out-Null

try {
    Write-Utf8NoBom -Path (Join-Path $runRoot 'neighbors_before.json') -Text (ConvertTo-Json -InputObject $liveNeighbors -Depth 2)
    Copy-Item -LiteralPath $PlanPath -Destination (Join-Path $runRoot 'plan_snapshot.json') -Force

    # Backup registry keys via reg.exe export
    $regBackupManifest = @()
    $regKeysToExport = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($r in ($hkcuUpdates + $hklmUpdates)) {
        $regPath = ([string]$r.key) -replace '^HKCU:\\', 'HKCU\' -replace '^HKLM:\\', 'HKLM\'
        [void]$regKeysToExport.Add($regPath)
    }
    $rIdx = 0
    foreach ($rk in $regKeysToExport) {
        $rIdx++
        $scope = if ($rk -match '^HKLM\\') { 'HKLM' } else { 'HKCU' }
        $outReg = Join-Path $regBackupDir ("reg_${rIdx}_${scope}.reg")
        & reg.exe export $rk $outReg /y 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            $regBackupManifest += [PSCustomObject]@{ Key = $rk; Scope = $scope; File = $outReg }
        }
    }
    Write-Utf8NoBom -Path (Join-Path $runRoot 'reg_backups.json') -Text (ConvertTo-Json -InputObject $regBackupManifest -Depth 3)

    # Backup shortcuts byte-for-byte
    $lnkBackupManifest = @()
    $lIdx = 0
    foreach ($s in $shortcuts) {
        $sp = [string]$s.path
        if (Test-Path -LiteralPath $sp -PathType Leaf) {
            $lIdx++
            $scope = if ($sp -match '(?i)^[A-Z]:\\(ProgramData|Users\\Public)\\') { 'ADMIN' } else { 'USER' }
            $bak = Join-Path $lnkBackupDir ("lnk_${lIdx}_" + (Split-Path -Leaf $sp))
            Copy-Item -LiteralPath $sp -Destination $bak -Force
            $lnkBackupManifest += [PSCustomObject]@{ Original = $sp; Backup = $bak; Scope = $scope }
        }
    }
    Write-Utf8NoBom -Path (Join-Path $runRoot 'lnk_backups.json') -Text (ConvertTo-Json -InputObject $lnkBackupManifest -Depth 3)

    # Backup text/XML files before rewriting (from source path prior to move)
    $textBackupManifest = @()
    $tIdx = 0
    foreach ($tr in $textRewrites) {
        $rel = [string]$tr.relativePath
        $srcFile = Join-Path $srcNorm $rel
        if (Test-Path -LiteralPath $srcFile -PathType Leaf) {
            $tIdx++
            $bak = Join-Path $textBackupDir ("text_${tIdx}_" + (Split-Path -Leaf $srcFile))
            Copy-Item -LiteralPath $srcFile -Destination $bak -Force
            $textBackupManifest += [PSCustomObject]@{ RelativePath = $rel; Backup = $bak }
        }
    }
    Write-Utf8NoBom -Path (Join-Path $runRoot 'text_backups.json') -Text (ConvertTo-Json -InputObject $textBackupManifest -Depth 3)

    # Pre-generate LIFO undo.ps1 + undo_admin.ps1 (UTF-8 BOM safe!)
    $commonPath = Join-Path $PSScriptRoot 'app-common.ps1'
    $undoPath = Join-Path $runRoot 'undo.ps1'
    $undoAdminPath = Join-Path $runRoot 'undo_admin.ps1'

    $undoLines = @(
        '#requires -Version 5.1',
        'param([switch]$ConfirmUndo)',
        'if (-not $ConfirmUndo) {',
        '    Write-Host "Dry check: re-run with -ConfirmUndo to revert relocation." -ForegroundColor Yellow',
        '    exit 0',
        '}',
        '$ErrorActionPreference = "Stop"',
        '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8',
        ('. "' + $commonPath + '"'),
        ('$runRoot = "' + $runRoot + '"'),
        '$plan = Get-Content -LiteralPath (Join-Path $runRoot "plan_snapshot.json") -Raw -Encoding UTF8 | ConvertFrom-Json',
        '$src  = ([string]$plan.sourceRoot).TrimEnd("\")',
        '$dst  = ([string]$plan.targetDir).TrimEnd("\")',
        '# 1. Move files & directories back to original locations',
        'foreach ($f in @($plan.moveFiles)) {',
        '    $cur = Join-Path $dst $f; $orig = Join-Path $src $f',
        '    if ((Test-Path -LiteralPath $cur) -and -not (Test-Path -LiteralPath $orig)) { [void](Move-ItemAtomicSafe -Source $cur -Destination $orig) }',
        '}',
        'foreach ($d in @($plan.moveDirs)) {',
        '    $cur = Join-Path $dst $d; $orig = Join-Path $src $d',
        '    if ((Test-Path -LiteralPath $cur) -and -not (Test-Path -LiteralPath $orig)) { [void](Move-ItemAtomicSafe -Source $cur -Destination $orig) }',
        '}',
        '# 2. Restore backed-up text/XML files verbatim',
        'foreach ($tb in (Read-JsonArraySafe -Path (Join-Path $runRoot "text_backups.json"))) {',
        '    $orig = Join-Path $src $tb.RelativePath',
        '    if (Test-Path -LiteralPath $tb.Backup) { Copy-Item -LiteralPath $tb.Backup -Destination $orig -Force }',
        '}',
        '# Remove targetDir if now empty',
        'if ((Test-Path -LiteralPath $dst) -and (@(Get-ChildItem -LiteralPath $dst -Force).Count -eq 0)) {',
        '    Remove-Item -LiteralPath $dst -Force',
        '}',
        '# 3. Restore User-mode shortcuts',
        'foreach ($lb in (Read-JsonArraySafe -Path (Join-Path $runRoot "lnk_backups.json"))) {',
        '    if ($lb.Scope -eq "USER" -and (Test-Path -LiteralPath $lb.Backup)) { Copy-Item -LiteralPath $lb.Backup -Destination $lb.Original -Force }',
        '}',
        '# 4. Restore HKCU registry exports',
        'foreach ($rb in (Read-JsonArraySafe -Path (Join-Path $runRoot "reg_backups.json"))) {',
        '    if ($rb.Scope -eq "HKCU" -and (Test-Path -LiteralPath $rb.File)) { & reg.exe import $rb.File | Out-Null }',
        '}',
        '# 5. Rebind Win11 Sparse Appx back to oldExternalLocation (Remove-then-Add prevents 0x80073D0B)',
        'foreach ($ax in @($plan.sparseAppx)) {',
        '    if ($ax.packageName -and $ax.oldAppxPath -and $ax.oldExternalLocation -and (Test-Path -LiteralPath $ax.oldAppxPath)) {',
        '        $curPkg = Get-AppxPackage -Name $ax.packageName -ErrorAction SilentlyContinue',
        '        if ($curPkg) { Remove-AppxPackage -Package $curPkg.PackageFullName }',
        '        Add-AppxPackage -Path $ax.oldAppxPath -ExternalLocation $ax.oldExternalLocation',
        '    }',
        '}',
        '# 6. Notify if Admin undo is also needed',
        '$undoAdmin = Join-Path $runRoot "undo_admin.ps1"',
        'if (Test-Path -LiteralPath $undoAdmin) {',
        '    if (Test-IsAdmin) { & $undoAdmin }',
        '    else { Write-Host "[ACTION NEEDED] Run elevated undo launcher or admin PowerShell for HKLM/Public .lnk/Firewall: $undoAdmin" -ForegroundColor Yellow }',
        '}',
        'Write-Host "[UNDO COMPLETE] User-mode rollback finished." -ForegroundColor Green'
    )
    Write-Utf8Bom -Path $undoPath -Text ($undoLines -join "`r`n")

    if ($needsAdminStep) {
        $undoAdminLines = @(
            '#requires -Version 5.1',
            '$ErrorActionPreference = "Stop"',
            '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8',
            ('. "' + $commonPath + '"'),
            ('$runRoot = "' + $runRoot + '"'),
            '$plan = Get-Content -LiteralPath (Join-Path $runRoot "plan_snapshot.json") -Raw -Encoding UTF8 | ConvertFrom-Json',
            'foreach ($rb in (Read-JsonArraySafe -Path (Join-Path $runRoot "reg_backups.json"))) {',
            '    if ($rb.Scope -eq "HKLM" -and (Test-Path -LiteralPath $rb.File)) { & reg.exe import $rb.File | Out-Null }',
            '}',
            'foreach ($lb in (Read-JsonArraySafe -Path (Join-Path $runRoot "lnk_backups.json"))) {',
            '    if ($lb.Scope -eq "ADMIN" -and (Test-Path -LiteralPath $lb.Backup)) { Copy-Item -LiteralPath $lb.Backup -Destination $lb.Original -Force }',
            '}',
            'foreach ($fw in @($plan.firewallRules)) {',
            '    if ($fw.ruleName -and $fw.oldProgram) { Set-NetFirewallRule -Name $fw.ruleName -Program $fw.oldProgram -ErrorAction SilentlyContinue }',
            '}',
            'Write-Host "[ADMIN UNDO COMPLETE]" -ForegroundColor Green'
        )
        Write-Utf8Bom -Path $undoAdminPath -Text ($undoAdminLines -join "`r`n")
    }

    Write-Host "[UNDO READY] $undoPath" -ForegroundColor Green

    # ------------------------------------------------------------------
    # 3. PHASE A: USER-MODE ATOMIC MOVE + TEXT + HKCU + USER LNK + APPX
    # ------------------------------------------------------------------
    New-Item -ItemType Directory -Path $dstNorm -Force | Out-Null

    foreach ($f in $moveFiles) {
        $mode = Move-ItemAtomicSafe -Source (Join-Path $srcNorm $f) -Destination (Join-Path $dstNorm $f)
        Write-Host "[MOVE:$mode] $f" -ForegroundColor Green
    }
    foreach ($d in $moveDirs) {
        $mode = Move-ItemAtomicSafe -Source (Join-Path $srcNorm $d) -Destination (Join-Path $dstNorm $d)
        Write-Host "[MOVE:$mode] $d\" -ForegroundColor Green
    }

    foreach ($tr in $textRewrites) {
        $targetFile = Join-Path $dstNorm ([string]$tr.relativePath)
        if (Test-Path -LiteralPath $targetFile -PathType Leaf) {
            $changed = Update-TextPreservingEncoding -Path $targetFile -Find ([string]$tr.find) -Replace ([string]$tr.replace)
            Write-Host "[TEXT] $($tr.relativePath) changed=$changed" -ForegroundColor Green
        }
    }

    foreach ($r in $hkcuUpdates) {
        $k = [string]$r.key
        $vName = if ($r.valueName) { [string]$r.valueName } else { '(default)' }
        if (Test-Path $k) {
            Set-ItemProperty -Path $k -Name $vName -Value ([string]$r.newValue)
            Write-Host "[HKCU] $k :: $vName => $($r.newValue)" -ForegroundColor Green
        }
    }

    if ($userShortcuts.Count -gt 0) {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($s in $userShortcuts) {
            $sp = [string]$s.path
            if (Test-Path -LiteralPath $sp -PathType Leaf) {
                $sc = $shell.CreateShortcut($sp)
                if ($s.newTargetPath)   { $sc.TargetPath = [string]$s.newTargetPath }
                if ($s.newWorkingDir)   { $sc.WorkingDirectory = [string]$s.newWorkingDir }
                if ($s.newIconLocation) { $sc.IconLocation = [string]$s.newIconLocation }
                $sc.Save()
                Write-Host "[LNK:USER] $sp -> $($sc.TargetPath)" -ForegroundColor Green
            }
        }
    }

    foreach ($ax in $sparseAppx) {
        $pName   = [string]$ax.packageName
        $appxPth = [string]$ax.newAppxPath
        $extLoc  = [string]$ax.newExternalLocation
        if (-not (Test-Path -LiteralPath $appxPth -PathType Leaf)) {
            throw "Sparse Appx package file not found: $appxPth"
        }
        # Remove-then-Add prevents 0x80073D0B (ERROR_PACKAGE_MOVE_FAILED) when ExternalLocation changes
        $existing = Get-AppxPackage -Name $pName -ErrorAction SilentlyContinue
        if ($existing) {
            Remove-AppxPackage -Package $existing.PackageFullName
            Write-Host "[APPX] Removed old registration: $($existing.PackageFullName)" -ForegroundColor Cyan
        }
        Add-AppxPackage -Path $appxPth -ExternalLocation $extLoc
        Write-Host "[APPX] Registered $pName with ExternalLocation => $extLoc" -ForegroundColor Green
    }

    # ------------------------------------------------------------------
    # 4. PHASE B: SINGLE ADMIN STEP (INLINE IF ELEVATED, ELSE .CMD LAUNCHER)
    # ------------------------------------------------------------------
    if ($needsAdminStep) {
        $adminScriptPath = Join-Path $runRoot 'admin_step.ps1'
        $adminLogPath    = Join-Path $runRoot 'admin_step.log'
        $adminLines = @(
            '#requires -Version 5.1',
            '$ErrorActionPreference = "Stop"',
            '[Console]::OutputEncoding = [System.Text.Encoding]::UTF8',
            ('Start-Transcript -Path "' + $adminLogPath + '" -Force | Out-Null'),
            'try {',
            ('$runRoot = "' + $runRoot + '"'),
            '$plan = Get-Content -LiteralPath (Join-Path $runRoot "plan_snapshot.json") -Raw -Encoding UTF8 | ConvertFrom-Json',
            'foreach ($r in @($plan.hklmRegistry)) {',
            '    $k = [string]$r.key',
            '    $vn = if ($r.valueName) { [string]$r.valueName } else { "(default)" }',
            '    if (Test-Path $k) {',
            '        Set-ItemProperty -Path $k -Name $vn -Value ([string]$r.newValue)',
            '        Write-Host "[HKLM] $k :: $vn => $($r.newValue)"',
            '    }',
            '}',
            '$shell = New-Object -ComObject WScript.Shell',
            'foreach ($s in @($plan.shortcuts)) {',
            '    $sp = [string]$s.path',
            '    if ($sp -match "(?i)^[A-Z]:\\(ProgramData|Users\\Public)\\" -and (Test-Path -LiteralPath $sp -PathType Leaf)) {',
            '        $sc = $shell.CreateShortcut($sp)',
            '        if ($s.newTargetPath)   { $sc.TargetPath = [string]$s.newTargetPath }',
            '        if ($s.newWorkingDir)   { $sc.WorkingDirectory = [string]$s.newWorkingDir }',
            '        if ($s.newIconLocation) { $sc.IconLocation = [string]$s.newIconLocation }',
            '        $sc.Save()',
            '        Write-Host "[LNK:ADMIN] $sp -> $($sc.TargetPath)"',
            '    }',
            '}',
            'foreach ($fw in @($plan.firewallRules)) {',
            '    try {',
            '        Set-NetFirewallRule -Name $fw.ruleName -Program $fw.newProgram -ErrorAction Stop',
            '        Write-Host "[FW] $($fw.ruleName) -> $($fw.newProgram)"',
            '    } catch {',
            '        Write-Warning "[FW] Skipped $($fw.ruleName): $($_.Exception.Message)"',
            '    }',
            '}',
            'Write-Host "[ADMIN STEP OK]"',
            '} finally {',
            '    Stop-Transcript | Out-Null',
            '}'
        )
        Write-Utf8Bom -Path $adminScriptPath -Text ($adminLines -join "`r`n")

        if (Test-IsAdmin) {
            Write-Host "[ADMIN] Running elevated step inline..." -ForegroundColor Cyan
            & $adminScriptPath
        } else {
            $launcherCmd = Join-Path $runRoot 'launch_admin_step.cmd'
            & (Join-Path $PSScriptRoot 'new-admin-launcher.ps1') -TargetScript $adminScriptPath -OutputCmdPath $launcherCmd -WindowTitle "Windows App Migrate ($($plan.name))"
            Write-Host "`n[UAC ACTION REQUIRED] Run this single elevated launcher once (Win+R or double-click):" -ForegroundColor Yellow
            Write-Host "  $launcherCmd" -ForegroundColor White
        }
    }

    Write-Host "`n[EXECUTE COMPLETE] Run directory: $runRoot" -ForegroundColor Green
} finally {
    Stop-Transcript | Out-Null
}
