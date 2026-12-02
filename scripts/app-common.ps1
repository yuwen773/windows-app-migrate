#requires -Version 5.1
<#
.SYNOPSIS
    Shared self-contained Windows PowerShell 5.1 primitives for windows-app-migrate.
    Zero external module dependencies; zero hardcoded paths or OS locales.
#>

function Test-IsAdmin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

function Write-Utf8Bom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Read-JsonArraySafe {
    <#
    .SYNOPSIS
        Reads a JSON array file safely in PowerShell 5.1 without scalar collapse
        or nested 1-element wrapper bugs.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    $parsed = $raw | ConvertFrom-Json
    if ($null -eq $parsed) { return @() }
    if ($parsed -is [System.Array]) { return @($parsed) }
    return @($parsed)
}

function Disable-ConsoleQuickEdit {
    <#
    .SYNOPSIS
        Disables Console QuickEdit Mode so accidental mouse clicks never freeze
        an elevated migration window.
    #>
    try {
        if (-not ('AppMigrate.Win32Console' -as [type])) {
            Add-Type -Namespace 'AppMigrate' -Name 'Win32Console' -MemberDefinition @'
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern IntPtr GetStdHandle(int nStdHandle);
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@ -ErrorAction Stop
        }
        $hIn = [AppMigrate.Win32Console]::GetStdHandle(-10)
        [uint32]$mode = 0
        if ([AppMigrate.Win32Console]::GetConsoleMode($hIn, [ref]$mode)) {
            $newMode = ($mode -band (-bnot 0x0040)) -bor 0x0080
            [void][AppMigrate.Win32Console]::SetConsoleMode($hIn, $newMode)
        }
    } catch {}
}

function Find-FileLockers {
    <#
    .SYNOPSIS
        Queries Windows Restart Manager (rstrtmgr.dll) to identify exact OS processes
        holding open file handles on the specified files.
    #>
    param([string[]]$FilePaths)

    $valid = @($FilePaths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -Unique)
    if ($valid.Count -eq 0) { return @() }

    if (-not ('AppMigrate.RestartManager' -as [type])) {
        Add-Type -Namespace 'AppMigrate' -Name 'RestartManager' -MemberDefinition @'
            [StructLayout(LayoutKind.Sequential)]
            public struct RM_UNIQUE_PROCESS {
                public int dwProcessId;
                public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime;
            }
            [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
            public struct RM_PROCESS_INFO {
                public RM_UNIQUE_PROCESS Process;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string strAppName;
                [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]  public string strServiceShortName;
                public int ApplicationType;
                public uint AppStatus;
                public uint TSSessionId;
                [MarshalAs(UnmanagedType.Bool)] public bool bRestartable;
            }
            [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
            public static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, string strSessionKey);
            [DllImport("rstrtmgr.dll")]
            public static extern int RmEndSession(uint pSessionHandle);
            [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
            public static extern int RmRegisterResources(uint pSessionHandle, uint nFiles, string[] rgsFilenames, uint nApplications, [In] RM_UNIQUE_PROCESS[] rgApplications, uint nServices, string[] rgsServiceNames);
            [DllImport("rstrtmgr.dll")]
            public static extern int RmGetList(uint dwSessionHandle, out uint pnProcInfoNeeded, ref uint pnProcInfo, [In, Out] RM_PROCESS_INFO[] rgAffectedApps, ref uint lpdwRebootReasons);
'@ -ErrorAction Stop
    }

    $results = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $batchSize = 40
    for ($i = 0; $i -lt $valid.Count; $i += $batchSize) {
        $end = [Math]::Min($i + $batchSize - 1, $valid.Count - 1)
        $batch = [string[]]@($valid[$i..$end])
        [uint32]$handle = 0
        $key = [Guid]::NewGuid().ToString('N')
        if ([AppMigrate.RestartManager]::RmStartSession([ref]$handle, 0, $key) -ne 0) { continue }
        try {
            if ([AppMigrate.RestartManager]::RmRegisterResources($handle, [uint32]$batch.Length, $batch, 0, $null, 0, $null) -ne 0) { continue }
            [uint32]$needed = 0
            [uint32]$count = 0
            [uint32]$reason = 0
            $rc = [AppMigrate.RestartManager]::RmGetList($handle, [ref]$needed, [ref]$count, $null, [ref]$reason)
            if ($rc -eq 234 -and $needed -gt 0) {
                $procs = New-Object 'AppMigrate.RestartManager+RM_PROCESS_INFO[]' $needed
                $count = $needed
                $rc2 = [AppMigrate.RestartManager]::RmGetList($handle, [ref]$needed, [ref]$count, $procs, [ref]$reason)
                if ($rc2 -eq 0) {
                    for ($k = 0; $k -lt $count; $k++) {
                        $pidVal = $procs[$k].Process.dwProcessId
                        if ($pidVal -eq $PID) { continue }
                        $appName = if ($procs[$k].strAppName) { $procs[$k].strAppName } else { "PID_$pidVal" }
                        [void]$results.Add("$appName (PID $pidVal)")
                    }
                }
            }
        } finally {
            [void][AppMigrate.RestartManager]::RmEndSession($handle)
        }
    }
    return @($results | Sort-Object)
}

function Move-ItemAtomicSafe {
    <#
    .SYNOPSIS
        Atomically moves a file or directory on the same NTFS volume via .NET APIs,
        or uses junction-safe robocopy (/E /MOVE /XJ) when crossing volumes.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) {
        throw "Move source not found: $Source"
    }
    if (Test-Path -LiteralPath $Destination) {
        throw "Move destination already exists (refusing overwrite): $Destination"
    }
    $destParent = Split-Path -Path $Destination -Parent
    if ($destParent -and -not (Test-Path -LiteralPath $destParent)) {
        New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    }

    $item = Get-Item -LiteralPath $Source -Force
    $srcRoot = [System.IO.Path]::GetPathRoot($Source)
    $dstRoot = [System.IO.Path]::GetPathRoot($Destination)
    $sameVol = [string]::Equals($srcRoot, $dstRoot, [System.StringComparison]::OrdinalIgnoreCase)

    if (-not $item.PSIsContainer) {
        if ($sameVol) {
            [System.IO.File]::Move($Source, $Destination)
        } else {
            Copy-Item -LiteralPath $Source -Destination $Destination -Force
            Remove-Item -LiteralPath $Source -Force
        }
        return 'FILE'
    }

    if ($sameVol) {
        [System.IO.Directory]::Move($Source, $Destination)
        return 'DIR_ATOMIC'
    } else {
        $rcArgs = @($Source, $Destination, '/E', '/MOVE', '/XJ', '/R:2', '/W:2', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
        & robocopy.exe @rcArgs | Out-Null
        if ($LASTEXITCODE -ge 8) {
            throw "Cross-volume robocopy failed (exit=$LASTEXITCODE): $Source -> $Destination"
        }
        return 'DIR_CROSS_VOLUME'
    }
}

function Update-TextPreservingEncoding {
    <#
    .SYNOPSIS
        Replaces literal substrings in a UTF-8 text/XML file while preserving original
        UTF-8 BOM vs no-BOM bytes.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Find,
        [Parameter(Mandatory = $true)][string]$Replace
    )
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $offset = if ($hasBom) { 3 } else { 0 }
    $text = [System.Text.Encoding]::UTF8.GetString($bytes, $offset, $bytes.Length - $offset)
    $updated = $text.Replace($Find, $Replace)
    if ([string]::Equals($text, $updated, [System.StringComparison]::Ordinal)) {
        return $false
    }
    $enc = New-Object System.Text.UTF8Encoding($hasBom)
    [System.IO.File]::WriteAllText($Path, $updated, $enc)
    return $true
}

function Get-CommonShortcutRoots {
    $roots = @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        [Environment]::GetFolderPath('StartMenu'),
        [Environment]::GetFolderPath('CommonStartMenu'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar')
    )
    return @($roots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
}

function Resolve-CanonicalPath {
    <#
    .SYNOPSIS
        Normalizes Windows 8.3 short paths (e.g. RUNNER~1) and trailing slashes
        into canonical long filesystem paths for reliable comparison.
    #>
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $trimmed = $Path.Trim().TrimEnd('\')
    if (Test-Path -LiteralPath $trimmed) {
        try {
            return (Get-Item -LiteralPath $trimmed -Force).FullName.TrimEnd('\')
        } catch {}
    }
    return [System.IO.Path]::GetFullPath($trimmed).TrimEnd('\')
}
