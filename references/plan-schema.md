# Relocation Plan JSON Schema (`invoke-app-relocate.ps1`)

[invoke-app-relocate.ps1](../scripts/invoke-app-relocate.ps1) reads a UTF-8 JSON plan file
passed via `-PlanPath`:

```powershell
# 1. Default Dry-Run preview (read-only, modifies nothing)
powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-app-relocate.ps1" -PlanPath .\plan.json

# 2. Authorized execution (ONLY after explicit user approval)
powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-app-relocate.ps1" -PlanPath .\plan.json -Execute -ConfirmedByUser
```

---

## Top-Level Fields

| Field | Type | Required | Reversible (`undo.ps1`) | Description |
|---|---|---|---|---|
| `name` | `string` | Yes | — | Short plan ID used in log & backup directory name (`%LOCALAPPDATA%\windows-app-migrate\runs\<ts>_<name>\`). |
| `sourceRoot` | `string` | Yes | Yes | Existing directory containing the app's files (shared parent for flat installs, or old app folder). |
| `targetDir` | `string` | Yes | Yes | Destination directory (must NOT exist yet; prevents accidental overwrites). |
| `moveFiles` | `string[]` | No | Yes | Exact whitelisted top-level filenames inside `sourceRoot` to move atomically into `targetDir`. |
| `moveDirs` | `string[]` | No | Yes | Exact whitelisted top-level directory names inside `sourceRoot` to move into `targetDir`. |
| `protectedNeighbors` | `string[]` | No | Guard | Hard-protected sibling names in `sourceRoot`; execution aborts immediately if any appears in `moveFiles` or `moveDirs`. |
| `textRewrites` | `object[]` | No | Yes | UTF-8 BOM-preserving literal replacements inside moved manifests/configs (`{ relativePath, find, replace }`). |
| `hkcuRegistry` | `object[]` | No | Yes | User-mode registry updates (`{ key, valueName, newValue }`). Exported to `.reg` before mutation. |
| `hklmRegistry` | `object[]` | No | Yes (Admin) | Machine-scope registry updates (`{ key, valueName, newValue }`). Runs in single UAC step. |
| `shortcuts` | `object[]` | No | Yes | `.lnk` shortcut updates (`{ path, newTargetPath, newWorkingDir, newIconLocation }`). Public/ProgramData `.lnk` automatically routed to Admin step. |
| `sparseAppx` | `object[]` | No | Yes | Win11 Sparse Appx rebinds (`{ packageName, oldAppxPath, oldExternalLocation, newAppxPath, newExternalLocation }`). Uses Remove-then-Add to prevent `0x80073D0B`. |
| `firewallRules` | `object[]` | No | Yes (Admin) | Windows Firewall rule program updates (`{ ruleName, oldProgram, newProgram }`). |
| `userDataCheckPaths` | `string[]` | No | Read-Only | Independent user-data paths verified intact during Stage 4 (`verify-relocation.ps1`). |

---

## Complete Example (`relocate-plan.json`)

```json
{
  "name": "box-flat-chat-app",
  "sourceRoot": "D:\\Apps",
  "targetDir": "D:\\Apps\\ChatApp",
  "moveFiles": [
    "ChatApp.exe",
    "Uninstall.xml",
    "vcruntime140.dll"
  ],
  "moveDirs": [
    "versions",
    "extension"
  ],
  "protectedNeighbors": [
    "Git",
    "VSCode",
    "portable-tool.exe"
  ],
  "textRewrites": [
    {
      "relativePath": "Uninstall.xml",
      "find": "D:\\Apps\\",
      "replace": "D:\\Apps\\ChatApp\\"
    },
    {
      "relativePath": "Uninstall.xml",
      "find": "path=\"D:\\Apps\"",
      "replace": "path=\"D:\\Apps\\ChatApp\""
    }
  ],
  "hkcuRegistry": [
    {
      "key": "HKCU:\\Software\\Classes\\chatapp\\shell\\open\\command",
      "valueName": "(default)",
      "newValue": "\"D:\\Apps\\ChatApp\\versions\\1.0\\launcher.exe\" \"%1\""
    }
  ],
  "hklmRegistry": [
    {
      "key": "HKLM:\\SOFTWARE\\WOW6432Node\\Vendor\\ChatApp",
      "valueName": "Install",
      "newValue": "D:\\Apps\\ChatApp"
    }
  ],
  "shortcuts": [
    {
      "path": "C:\\Users\\Public\\Desktop\\ChatApp.lnk",
      "newTargetPath": "D:\\Apps\\ChatApp\\ChatApp.exe",
      "newWorkingDir": "D:\\Apps\\ChatApp",
      "newIconLocation": "D:\\Apps\\ChatApp\\ChatApp.exe,0"
    }
  ],
  "sparseAppx": [
    {
      "packageName": "ChatAppExtension",
      "oldAppxPath": "D:\\Apps\\extension\\ChatAppExtension.appx",
      "oldExternalLocation": "D:\\Apps\\extension",
      "newAppxPath": "D:\\Apps\\ChatApp\\extension\\ChatAppExtension.appx",
      "newExternalLocation": "D:\\Apps\\ChatApp\\extension"
    }
  ],
  "firewallRules": [
    {
      "ruleName": "{00000000-0000-0000-0000-000000000001}",
      "oldProgram": "D:\\Apps\\ChatApp.exe",
      "newProgram": "D:\\Apps\\ChatApp\\ChatApp.exe"
    }
  ],
  "userDataCheckPaths": [
    "D:\\Personal\\ChatAppData"
  ]
}
```
