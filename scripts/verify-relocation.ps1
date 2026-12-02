#requires -Version 5.1
<#
.SYNOPSIS
    Automated post-migration verification gate for windows-app-migrate.
    Reads a completed run directory (plan_snapshot.json + neighbors_before.json)
    and verifies neighbor integrity, cleanliness, target completeness, registry,
    shortcuts, Win11 Sparse Appx, firewall rules, and user data boundaries.
#>
param(
    [Parameter(Mandatory = $true)][string]$RunDir
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'app-common.ps1')

if (-not (Test-Path -LiteralPath $RunDir -PathType Container)) {
    throw "RunDir not found: $RunDir"
}

$planPath = Join-Path $RunDir 'plan_snapshot.json'
$nbPath   = Join-Path $RunDir 'neighbors_before.json'
if (-not (Test-Path -LiteralPath $planPath)) { throw "plan_snapshot.json missing in $RunDir" }

$plan = Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json
$srcNorm = ([string]$plan.sourceRoot).TrimEnd('\')
$dstNorm = ([string]$plan.targetDir).TrimEnd('\')
$dstLeaf = Split-Path -Leaf $dstNorm
$isInPlaceBox = [string]::Equals((Split-Path -Parent $dstNorm).TrimEnd('\'), $srcNorm, [System.StringComparison]::OrdinalIgnoreCase)

$pass = 0; $fail = 0
function Assert-Check {
    param([string]$Name, [bool]$Condition, [string]$Detail)
    if ($Condition) {
        $script:pass++
        Write-Host "[PASS] $Name :: $Detail" -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host "[FAIL] $Name :: $Detail" -ForegroundColor Red
    }
}

Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Windows App Migrate - Post-Migration Verification Gate" -ForegroundColor Cyan
Write-Host " RunDir : $RunDir" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan

# 1. Protected Neighbor Integrity (using Read-JsonArraySafe to avoid PS 5.1 array wrapping)
if (Test-Path -LiteralPath $nbPath) {
    $beforeNb = Read-JsonArraySafe -Path $nbPath
    $afterNb  = @(Get-ChildItem -LiteralPath $srcNorm -Force -ErrorAction SilentlyContinue | Where-Object {
        -not ($isInPlaceBox -and [string]::Equals($_.Name, $dstLeaf, [System.StringComparison]::OrdinalIgnoreCase))
    } | Select-Object -ExpandProperty Name | Sort-Object)
    $diff = @(Compare-Object -ReferenceObject $beforeNb -DifferenceObject $afterNb)
    Assert-Check 'Protected Neighbor Integrity' ($diff.Count -eq 0) ("Before=$($beforeNb.Count), After=$($afterNb.Count), Diff=$($diff.Count)")
}

# 2. Target completeness & Old-root cleanliness
$missingInDst = @()
$stillInSrc   = @()
foreach ($n in (@($plan.moveFiles) + @($plan.moveDirs))) {
    if (-not $n) { continue }
    if (-not (Test-Path -LiteralPath (Join-Path $dstNorm $n))) { $missingInDst += $n }
    if (Test-Path -LiteralPath (Join-Path $srcNorm $n))       { $stillInSrc += $n }
}
Assert-Check 'Old-Root Cleanliness' ($stillInSrc.Count -eq 0) ("Remaining moved items in old root=$($stillInSrc.Count)")
Assert-Check 'Target Completeness' ($missingInDst.Count -eq 0) ("Missing items in target=$($missingInDst.Count)")

# 3. Text/XML rewrites applied
foreach ($tr in @($plan.textRewrites)) {
    if (-not $tr) { continue }
    $tf = Join-Path $dstNorm ([string]$tr.relativePath)
    if (Test-Path -LiteralPath $tf -PathType Leaf) {
        $raw = Get-Content -LiteralPath $tf -Raw -Encoding UTF8
        $hasReplace = $raw.Contains([string]$tr.replace)
        Assert-Check ("Text Rewrite ($($tr.relativePath))") $hasReplace ("Contains expected replacement='$($tr.replace)'")
    } else {
        Assert-Check ("Text Rewrite ($($tr.relativePath))") $false "File not found: $tf"
    }
}

# 4. HKCU & HKLM Registry
foreach ($r in (@($plan.hkcuRegistry) + @($plan.hklmRegistry))) {
    if (-not $r) { continue }
    $k = [string]$r.key
    $vn = if ($r.valueName) { [string]$r.valueName } else { '(default)' }
    $actual = if (Test-Path $k) { (Get-ItemProperty -Path $k -Name $vn -ErrorAction SilentlyContinue).$vn } else { '<missing>' }
    Assert-Check ("Registry ($k :: $vn)") ([string]$actual -eq [string]$r.newValue) ("Actual=$actual")
}

# 5. Shortcuts (.lnk) - normalize Windows 8.3 short paths (e.g. RUNNER~1 vs runneradmin)
$shell = New-Object -ComObject WScript.Shell
foreach ($s in @($plan.shortcuts)) {
    if (-not $s) { continue }
    $sp = [string]$s.path
    if (Test-Path -LiteralPath $sp -PathType Leaf) {
        $sc = $shell.CreateShortcut($sp)
        $ok = $true
        if ($s.newTargetPath) {
            $actT = Resolve-CanonicalPath -Path $sc.TargetPath
            $expT = Resolve-CanonicalPath -Path ([string]$s.newTargetPath)
            if (-not [string]::Equals($actT, $expT, [System.StringComparison]::OrdinalIgnoreCase)) { $ok = $false }
        }
        if ($s.newWorkingDir) {
            $actW = Resolve-CanonicalPath -Path $sc.WorkingDirectory
            $expW = Resolve-CanonicalPath -Path ([string]$s.newWorkingDir)
            if (-not [string]::Equals($actW, $expW, [System.StringComparison]::OrdinalIgnoreCase)) { $ok = $false }
        }
        Assert-Check ("Shortcut ($(Split-Path -Leaf $sp))") $ok ("Target=$($sc.TargetPath) | WorkDir=$($sc.WorkingDirectory)")
    } else {
        Assert-Check ("Shortcut ($sp)") $false "File not found"
    }
}

# 6. Win11 Sparse Appx ExternalLocation
foreach ($ax in @($plan.sparseAppx)) {
    if (-not $ax) { continue }
    $pkg = Get-AppxPackage -Name ([string]$ax.packageName) -ErrorAction SilentlyContinue
    $extQuery = (& reg.exe query 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel\StateRepository\Cache\PackageExternalLocation' /s /f ([string]$ax.newExternalLocation) /d 2>$null) -join "`n"
    $ok = ($null -ne $pkg -and $pkg.Status -eq 'Ok' -and $extQuery.IndexOf([string]$ax.newExternalLocation, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
    Assert-Check ("Sparse Appx ($($ax.packageName))") $ok ("Status=$(if($pkg){$pkg.Status}else{'Missing'}), ExpectedExternal=$($ax.newExternalLocation)")
}

# 7. Firewall rules
foreach ($fw in @($plan.firewallRules)) {
    if (-not $fw) { continue }
    $rule = Get-NetFirewallRule -Name ([string]$fw.ruleName) -ErrorAction SilentlyContinue
    $flt  = if ($rule) { Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $rule -ErrorAction SilentlyContinue } else { $null }
    $ok   = ($null -ne $flt -and [string]::Equals($flt.Program, [string]$fw.newProgram, [System.StringComparison]::OrdinalIgnoreCase))
    Assert-Check ("Firewall ($($fw.ruleName))") $ok ("Program=$(if($flt){$flt.Program}else{'<missing>'})")
}

# 8. User Data check paths intact
foreach ($ud in @($plan.userDataCheckPaths)) {
    if (-not $ud) { continue }
    Assert-Check ("User Data Intact") (Test-Path -LiteralPath ([string]$ud)) ("Path=$ud")
}

Write-Host "`n============================================================" -ForegroundColor Cyan
Write-Host (" VERIFICATION SUMMARY: PASS=$pass | FAIL=$fail") -ForegroundColor $(if ($fail -eq 0) { 'Green' } else { 'Red' })
Write-Host "============================================================" -ForegroundColor Cyan
if ($fail -gt 0) { exit 1 }
exit 0
