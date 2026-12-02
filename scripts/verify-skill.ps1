#requires -Version 5.1
<#
.SYNOPSIS
    Automated Skill Verification Gate for windows-app-migrate.
    Validates:
      1. Frontmatter (quick_validate.py with -X utf8 + standalone validate_frontmatter.py)
      2. PowerShell 5.1 AST syntax check across every script in scripts/
      3. Zero-Hardcode & Privacy Static Gate (with optional .privacy-denylist.local)
      4. End-to-End Isolated Sandbox Test:
         Auth Gate Block (exit 2) -> Neighbor Guard Block -> Dry-Run (0 mutations) ->
         Authorized Execute (atomic boxing + manifest rewrite + .lnk rewrite + neighbor intact) ->
         verify-relocation.ps1 PASS -> LIFO undo.ps1 Rollback -> 100% restored!
      5. Zero-arg smoke test on app-audit.ps1
#>

$ErrorActionPreference = 'Continue'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$skillDir  = Split-Path -Parent $scriptDir
$failures  = @()

function Pass { param([string]$m) Write-Host "[PASS] $m" -ForegroundColor Green }
function Fail { param([string]$m) Write-Host "[FAIL] $m" -ForegroundColor Red; $script:failures += $m }

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Windows App Migrate - Skill Verification Gate" -ForegroundColor Cyan
Write-Host " Skill Dir: $skillDir" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Frontmatter Validation (standalone + skill-creator quick_validate.py if present)
$pythonExe = (Get-Command python -ErrorAction SilentlyContinue).Source
$localFm = Join-Path $skillDir 'tests\validate_frontmatter.py'
if ($pythonExe -and (Test-Path -LiteralPath $localFm)) {
    $fmOut = & $pythonExe -X utf8 $localFm (Join-Path $skillDir 'SKILL.md') 2>&1
    if ($LASTEXITCODE -eq 0) { Pass "validate_frontmatter.py OK" }
    else { Fail ("validate_frontmatter.py failed: " + ($fmOut -join ' ')) }
}

$validator = @(
    (Join-Path $env:USERPROFILE ".agents\skills\skill-creator\scripts\quick_validate.py"),
    (Join-Path $env:USERPROFILE ".claude\skills\skill-creator\scripts\quick_validate.py")
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if ($validator -and $pythonExe) {
    $prevPyUtf8 = $env:PYTHONUTF8
    try {
        $env:PYTHONUTF8 = '1'
        $vOut = & $pythonExe -X utf8 $validator $skillDir 2>&1
    } finally {
        if ($null -eq $prevPyUtf8) { Remove-Item Env:PYTHONUTF8 -ErrorAction SilentlyContinue }
        else { $env:PYTHONUTF8 = $prevPyUtf8 }
    }
    if ($LASTEXITCODE -eq 0) { Pass "quick_validate.py: $($vOut -join ' ')" }
    else { Fail ("quick_validate.py failed: " + ($vOut -join ' ')) }
} else {
    Write-Host "[SKIP] quick_validate.py unavailable" -ForegroundColor Yellow
}

# 2. PowerShell 5.1 AST syntax check for every script in scripts/
$psFiles = @(Get-ChildItem -Path $scriptDir -Filter '*.ps1' | Sort-Object Name)
foreach ($f in $psFiles) {
    $tokens = $null; $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    if ($errors.Count -eq 0) { Pass "AST syntax OK: $($f.Name)" }
    else { Fail ("AST syntax error in $($f.Name): " + ($errors -join '; ')) }
}

# 3. Zero-Hardcode & Privacy Static Gate
$patterns = New-Object System.Collections.Generic.List[string]
$patterns.Add('C:\\Users\\(?!dev\\|user\\|YourName|runneradmin|runner|Administrator|Default|Public|<user>|<name>|<username>)[A-Za-z0-9._<>-]+')
$patterns.Add('sk-[A-Za-z0-9]{20,}')
$patterns.Add('ghp_[A-Za-z0-9]{20,}')
$patterns.Add('AKIA[0-9A-Z]{16}')
$patterns.Add('-----BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY-----')
$patterns.Add('D:\\programe')

$localDenylist = Join-Path $skillDir '.privacy-denylist.local'
if (Test-Path -LiteralPath $localDenylist) {
    Get-Content -LiteralPath $localDenylist -Encoding UTF8 | ForEach-Object {
        $line = $_.Trim()
        if ($line -and -not $line.StartsWith('#')) { $patterns.Add($line) }
    }
}
$forbiddenPattern = ($patterns | ForEach-Object { "(?:$_)" }) -join '|'

$scanFiles = @(Get-ChildItem -Path $skillDir -Recurse -File | Where-Object {
    $_.Name -ne '.privacy-denylist.local' -and
    $_.Name -ne 'verify-skill.ps1' -and
    $_.FullName -notmatch '\\\.git\\' -and
    $_.Extension -notin @('.gif','.png','.jpg','.ico','.skill')
})
$leaks = @()
foreach ($sf in $scanFiles) {
    $hits = @(Select-String -Path $sf.FullName -Pattern $forbiddenPattern -ErrorAction SilentlyContinue)
    foreach ($h in $hits) { $leaks += "$($sf.Name):$($h.LineNumber) -> $($h.Line.Trim())" }
}
if ($leaks.Count -eq 0) {
    Pass "No private path / secret / hardcoded personal directory across $($scanFiles.Count) skill files"
} else {
    Fail ("Hardcode/Privacy hits found:" + [Environment]::NewLine + "  " + ($leaks -join ([Environment]::NewLine + "  ")))
}

# 4. Zero-arg smoke test on app-audit.ps1
$auditOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'app-audit.ps1') 2>&1)
if ($LASTEXITCODE -eq 0 -and ($auditOut -join "`n") -match 'Usage:') {
    Pass "app-audit.ps1 zero-arg help OK"
} else {
    Fail ("app-audit.ps1 zero-arg smoke failed (exit=$LASTEXITCODE)")
}

# 5. End-to-End Isolated Sandbox Test:
#    Auth Gate -> Neighbor Guard -> Dry-Run -> Authorized Execute -> verify-relocation -> LIFO Undo
$tempCanonical = (Get-Item -LiteralPath $env:TEMP -Force).FullName.TrimEnd('\')
$sandbox = Join-Path $tempCanonical ("win_app_migrate_sandbox_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    $srcDir   = Join-Path $sandbox 'SharedApps'
    $dstDir   = Join-Path $srcDir  'DemoApp'
    $runDir   = Join-Path $sandbox 'RunLogs'
    $userData = Join-Path $sandbox 'UserData'
    $lnkPath  = Join-Path $sandbox 'DemoApp.lnk'

    New-Item -ItemType Directory -Path (Join-Path $srcDir 'versions\1.0') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $srcDir 'NeighborApp')  -Force | Out-Null
    New-Item -ItemType Directory -Path $userData -Force | Out-Null

    Set-Content -LiteralPath (Join-Path $srcDir 'DemoApp.exe') -Value 'FAKE_EXE' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'runtime.dll') -Value 'FAKE_DLL' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'neighbor.exe') -Value 'NEIGHBOR' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'NeighborApp\keep.txt') -Value 'KEEP' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'versions\1.0\core.dat') -Value 'CORE' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $userData 'history.db') -Value 'DATA' -Encoding ASCII

    $xmlBody = "<Uninstall><Files><Dir path=`"$srcDir`"/><Dir path=`"$srcDir\versions`"/><File path=`"$srcDir\DemoApp.exe`"/></Files></Uninstall>"
    [System.IO.File]::WriteAllText((Join-Path $srcDir 'Uninstall.xml'), $xmlBody, (New-Object System.Text.UTF8Encoding($false)))

    # Create sandbox .lnk
    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($lnkPath)
    $sc.TargetPath = Join-Path $srcDir 'DemoApp.exe'
    $sc.WorkingDirectory = $srcDir
    $sc.Save()

    # Build valid plan JSON
    $planObj = [PSCustomObject]@{
        name               = 'sandbox-demo-app'
        sourceRoot         = $srcDir
        targetDir          = $dstDir
        moveFiles          = @('DemoApp.exe', 'runtime.dll', 'Uninstall.xml')
        moveDirs           = @('versions')
        protectedNeighbors = @('NeighborApp', 'neighbor.exe')
        textRewrites       = @(
            [PSCustomObject]@{ relativePath = 'Uninstall.xml'; find = ($srcDir + '\'); replace = ($dstDir + '\') },
            [PSCustomObject]@{ relativePath = 'Uninstall.xml'; find = ('path="' + $srcDir + '"'); replace = ('path="' + $dstDir + '"') }
        )
        shortcuts          = @(
            [PSCustomObject]@{
                path            = $lnkPath
                newTargetPath   = (Join-Path $dstDir 'DemoApp.exe')
                newWorkingDir   = $dstDir
                newIconLocation = ((Join-Path $dstDir 'DemoApp.exe') + ',0')
            }
        )
        userDataCheckPaths = @($userData)
    }
    $planPath = Join-Path $sandbox 'plan.json'
    [System.IO.File]::WriteAllText($planPath, ($planObj | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    $relocScript = Join-Path $scriptDir 'invoke-app-relocate.ps1'
    $verScript   = Join-Path $scriptDir 'verify-relocation.ps1'

    # 5a. Audit live sandbox (read-only): flat install WITH sibling app MUST detect True
    $audOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'app-audit.ps1') -TargetExe (Join-Path $srcDir 'DemoApp.exe') -SkipRegistryScan 2>&1)
    if ($LASTEXITCODE -eq 0 -and ($audOut -join "`n") -match 'Flat/Shared Parent Detected = True') {
        Pass "Sandbox app-audit.ps1 detected flat install & protected neighbors"
    } else {
        Fail "Sandbox app-audit.ps1 failed to detect flat install (exit=$LASTEXITCODE)"
    }

    # 5a-2. Regression test: dedicated subfolder with a runtime .log file MUST NOT trigger false flat-install hazard
    $dedDir = Join-Path $sandbox 'DedicatedApp'
    New-Item -ItemType Directory -Path $dedDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $dedDir 'SoloApp.exe') -Value 'FAKE_EXE' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $dedDir 'beacon_report.log') -Value '' -Encoding ASCII
    $dedXml = "<Uninstall><Files><Dir path=`"$dedDir`"/><File path=`"$dedDir\SoloApp.exe`"/></Files></Uninstall>"
    [System.IO.File]::WriteAllText((Join-Path $dedDir 'Uninstall.xml'), $dedXml, (New-Object System.Text.UTF8Encoding($false)))
    $dedOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'app-audit.ps1') -TargetExe (Join-Path $dedDir 'SoloApp.exe') -SkipRegistryScan 2>&1)
    if ($LASTEXITCODE -eq 0 -and ($dedOut -join "`n") -match 'Flat/Shared Parent Detected = False') {
        Pass "Regression: dedicated subfolder + runtime .log does NOT falsely flag flat install"
    } else {
        Fail "Regression: dedicated subfolder + runtime .log falsely flagged flat install (exit=$LASTEXITCODE)"
    }

    # 5b. Auth Gate Block (-Execute without -ConfirmedByUser MUST exit 2)
    $null = @(powershell -NoProfile -ExecutionPolicy Bypass -File $relocScript -PlanPath $planPath -Execute -RunRootOverride $runDir 2>&1)
    if ($LASTEXITCODE -eq 2 -and -not (Test-Path -LiteralPath $dstDir)) {
        Pass "Auth Gate blocked unconfirmed -Execute (exit=2, 0 mutations)"
    } else {
        Fail "Auth Gate failed (exit=$LASTEXITCODE, dstExists=$(Test-Path -LiteralPath $dstDir))"
    }

    # 5c. Neighbor Guard Block
    $badPlan = $planObj | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    $badPlan.moveFiles = @('DemoApp.exe', 'neighbor.exe')
    $badPlanPath = Join-Path $sandbox 'bad-plan.json'
    [System.IO.File]::WriteAllText($badPlanPath, ($badPlan | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    $badOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File $relocScript -PlanPath $badPlanPath -RunRootOverride $runDir 2>&1)
    if ($LASTEXITCODE -ne 0 -and ($badOut -join "`n") -match 'NEIGHBOR SAFETY GUARD TRIGGERED') {
        Pass "Neighbor Safety Guard rejected plan touching protected sibling"
    } else {
        Fail "Neighbor Safety Guard did not block protected sibling"
    }

    # 5d. Default Dry-Run preview (0 mutations)
    $dryOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File $relocScript -PlanPath $planPath -RunRootOverride $runDir 2>&1)
    if ($LASTEXITCODE -eq 0 -and ($dryOut -join "`n") -match 'DRY-RUN COMPLETE' -and -not (Test-Path -LiteralPath $dstDir)) {
        Pass "Sandbox Dry-Run preview OK (0 mutations)"
    } else {
        Fail "Sandbox Dry-Run preview failed (exit=$LASTEXITCODE)"
    }

    # 5e. Authorized Execute
    $exOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File $relocScript -PlanPath $planPath -Execute -ConfirmedByUser -RunRootOverride $runDir 2>&1)
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath (Join-Path $dstDir 'DemoApp.exe')) -and (Test-Path -LiteralPath (Join-Path $srcDir 'neighbor.exe'))) {
        Pass "Sandbox Authorized Execute boxed app atomically with neighbors untouched"
    } else {
        Fail ("Sandbox Authorized Execute failed (exit=$LASTEXITCODE): " + ($exOut -join ' '))
    }

    # 5f. Post-Migration Verification Gate (verify-relocation.ps1)
    $verOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File $verScript -RunDir $runDir 2>&1)
    if ($LASTEXITCODE -eq 0 -and ($verOut -join "`n") -match 'FAIL=0') {
        Pass "Sandbox verify-relocation.ps1 passed 100% of assertions"
    } else {
        Fail ("Sandbox verify-relocation.ps1 failed (exit=$LASTEXITCODE): " + ($verOut -join ' '))
    }

    # 5g. LIFO Undo Rollback
    $undoScript = Join-Path $runDir 'undo.ps1'
    $unOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File $undoScript -ConfirmUndo 2>&1)
    $scRestored = $shell.CreateShortcut($lnkPath)
    $xmlRestored = Get-Content -LiteralPath (Join-Path $srcDir 'Uninstall.xml') -Raw -Encoding UTF8
    $undoOk = ($LASTEXITCODE -eq 0) -and
              (Test-Path -LiteralPath (Join-Path $srcDir 'DemoApp.exe')) -and
              (Test-Path -LiteralPath (Join-Path $srcDir 'versions\1.0\core.dat')) -and
              (-not (Test-Path -LiteralPath $dstDir)) -and
              ($scRestored.TargetPath -eq (Join-Path $srcDir 'DemoApp.exe')) -and
              ($xmlRestored -eq $xmlBody)
    if ($undoOk) {
        Pass "Sandbox LIFO undo.ps1 reverted files, Uninstall.xml, and .lnk 100%"
    } else {
        Fail ("Sandbox LIFO undo.ps1 verification failed (exit=$LASTEXITCODE): " + ($unOut -join ' '))
    }
} finally {
    if (Test-Path -LiteralPath $sandbox) {
        Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "`n============================================================" -ForegroundColor Cyan
if ($failures.Count -eq 0) {
    Write-Host "ALL VERIFICATION GATES PASSED!" -ForegroundColor Green
    exit 0
} else {
    Write-Host "VERIFICATION FAILED ($($failures.Count) issues):" -ForegroundColor Red
    foreach ($x in $failures) { Write-Host "  - $x" -ForegroundColor Red }
    exit 1
}
