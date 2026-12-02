#requires -Version 5.1
<#
.SYNOPSIS
    Runs a REAL isolated sandbox session of windows-app-migrate (Audit -> Auth Gate Block ->
    Authorized Execute + Verify -> LIFO Undo) and writes redacted output to
    demo/captured_session.json for reproducible GIF rendering via demo/render_demo_gif.py.
#>

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$demoDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot  = Split-Path -Parent $demoDir
$scriptDir = Join-Path $repoRoot 'scripts'
$outJson   = Join-Path $demoDir 'captured_session.json'

$sandbox = Join-Path $env:TEMP ("win_app_migrate_demo_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$srcDir  = Join-Path $sandbox 'Apps'
$dstDir  = Join-Path $srcDir 'ChatApp'
$runDir  = Join-Path $sandbox 'Runs\20261202_chatapp_box'
$dataDir = Join-Path $sandbox 'SocialMedia\ChatApp'
$lnkPath = Join-Path $sandbox 'ChatApp.lnk'

function Redact-Lines {
    param([object[]]$Lines)
    $out = New-Object 'System.Collections.Generic.List[string]'
    foreach ($ln in $Lines) {
        $s = [string]$ln
        $s = $s.Replace($sandbox, 'D:\DemoBox')
        $s = $s.Replace($env:USERPROFILE, 'C:\Users\YourName')
        $out.Add($s)
    }
    return ,($out.ToArray())
}

try {
    New-Item -ItemType Directory -Path (Join-Path $srcDir 'versions\9.9') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $srcDir 'extension') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $srcDir 'Git') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $srcDir 'VSCode') -Force | Out-Null
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null

    Set-Content -LiteralPath (Join-Path $srcDir 'ChatApp.exe') -Value 'APP' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'vcruntime140.dll') -Value 'DLL' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'shell_ext_64.dll') -Value 'DLL' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'portable-tool.exe') -Value 'NEIGHBOR' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'versions\9.9\core.dat') -Value 'CORE' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $srcDir 'extension\ext.dll') -Value 'EXT' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $dataDir 'history.db') -Value 'DATA' -Encoding ASCII

    $xmlBody = "<Uninstall><Files><Dir path=`"$srcDir`"/><Dir path=`"$srcDir\versions`"/><Dir path=`"$srcDir\extension`"/><File path=`"$srcDir\ChatApp.exe`"/><File path=`"$srcDir\vcruntime140.dll`"/><File path=`"$srcDir\shell_ext_64.dll`"/></Files></Uninstall>"
    [System.IO.File]::WriteAllText((Join-Path $srcDir 'Uninstall.xml'), $xmlBody, (New-Object System.Text.UTF8Encoding($false)))

    $shell = New-Object -ComObject WScript.Shell
    $sc = $shell.CreateShortcut($lnkPath)
    $sc.TargetPath = Join-Path $srcDir 'ChatApp.exe'
    $sc.WorkingDirectory = $srcDir
    $sc.Save()

    $planObj = [PSCustomObject]@{
        name               = 'box-flat-chatapp'
        sourceRoot         = $srcDir
        targetDir          = $dstDir
        moveFiles          = @('ChatApp.exe', 'vcruntime140.dll', 'shell_ext_64.dll', 'Uninstall.xml')
        moveDirs           = @('versions', 'extension')
        protectedNeighbors = @('Git', 'VSCode', 'portable-tool.exe')
        textRewrites       = @(
            [PSCustomObject]@{ relativePath = 'Uninstall.xml'; find = ($srcDir + '\'); replace = ($dstDir + '\') },
            [PSCustomObject]@{ relativePath = 'Uninstall.xml'; find = ('path="' + $srcDir + '"'); replace = ('path="' + $dstDir + '"') }
        )
        shortcuts          = @(
            [PSCustomObject]@{
                path            = $lnkPath
                newTargetPath   = (Join-Path $dstDir 'ChatApp.exe')
                newWorkingDir   = $dstDir
                newIconLocation = ((Join-Path $dstDir 'ChatApp.exe') + ',0')
            }
        )
        userDataCheckPaths = @($dataDir)
    }
    $planPath = Join-Path $sandbox 'plan.json'
    [System.IO.File]::WriteAllText($planPath, ($planObj | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    # Scene 1: Read-Only 4-Signal Audit
    $s1Out = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'app-audit.ps1') -TargetExe (Join-Path $srcDir 'ChatApp.exe') -SkipRegistryScan 2>&1)
    $s1Code = $LASTEXITCODE

    # Scene 2: Auth Gate Block (exit 2)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $s2Out = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'invoke-app-relocate.ps1') -PlanPath $planPath -Execute -RunRootOverride $runDir 2>&1)
    $s2Code = $LASTEXITCODE
    $ErrorActionPreference = $prevEap

    # Scene 3: Authorized Execute + Post-Migration Verification
    $s3aOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'invoke-app-relocate.ps1') -PlanPath $planPath -Execute -ConfirmedByUser -RunRootOverride $runDir 2>&1)
    $s3bOut = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $scriptDir 'verify-relocation.ps1') -RunDir $runDir 2>&1)
    $s3Code = $LASTEXITCODE
    $s3Merged = @($s3aOut | Where-Object { $_ -match '^\[(OK|UNDO|MOVE|TEXT|LNK|EXECUTE)' }) + @('--- verify-relocation.ps1 ---') + $s3bOut

    # Scene 4: LIFO Undo Rollback
    $s4Out = @(powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $runDir 'undo.ps1') -ConfirmUndo 2>&1)
    $s4Code = $LASTEXITCODE
    $s4Extra = @(
        "[VERIFIED] ChatApp.exe restored to D:\DemoBox\Apps: " + (Test-Path -LiteralPath (Join-Path $srcDir 'ChatApp.exe')),
        "[VERIFIED] Target subfolder removed cleanly: " + (-not (Test-Path -LiteralPath $dstDir)),
        "[VERIFIED] Shortcut Target restored: " + ($shell.CreateShortcut($lnkPath).TargetPath.Replace($sandbox, 'D:\DemoBox'))
    )

    $payload = [PSCustomObject]@{
        capturedAt = (Get-Date -Format 'yyyy-MM-dd')
        scenes     = @(
            [PSCustomObject]@{
                pill     = '1. Read-Only Audit'
                title    = 'Stage 1: 4-Signal Attribution & Protected Sibling Detection (Zero Mutations)'
                command  = '.\scripts\app-audit.ps1 -TargetExe D:\DemoBox\Apps\ChatApp.exe'
                exitCode = $s1Code
                lines    = (Redact-Lines -Lines $s1Out)
            },
            [PSCustomObject]@{
                pill     = '2. Auth Gate'
                title    = 'Safety Gate: Unconfirmed -Execute Blocked Before Any File Moves'
                command  = '.\scripts\invoke-app-relocate.ps1 -PlanPath .\plan.json -Execute'
                exitCode = $s2Code
                lines    = (Redact-Lines -Lines $s2Out)
            },
            [PSCustomObject]@{
                pill     = '3. Box & Verify'
                title    = 'Stage 3-4: Atomic Boxing + Manifest/.lnk Remap + Neighbor Integrity Diff=0'
                command  = '.\scripts\invoke-app-relocate.ps1 -PlanPath .\plan.json -Execute -ConfirmedByUser'
                exitCode = $s3Code
                lines    = (Redact-Lines -Lines $s3Merged)
            },
            [PSCustomObject]@{
                pill     = '4. LIFO Undo'
                title    = 'Reversible Rollback: 100% Restoration of Files, Manifest & Shortcuts'
                command  = '.\undo.ps1 -ConfirmUndo'
                exitCode = $s4Code
                lines    = (Redact-Lines -Lines (@($s4Out) + @($s4Extra)))
            }
        )
    }

    [System.IO.File]::WriteAllText($outJson, ($payload | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "Captured real sandbox demo -> $outJson" -ForegroundColor Green
} finally {
    if (Test-Path -LiteralPath $sandbox) {
        Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
    }
}
