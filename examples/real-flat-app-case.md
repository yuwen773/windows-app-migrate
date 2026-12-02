# Real-World Flat-Install Boxing Case Study (Anonymized)

> Host profile: Windows 11 developer workstation, 1 TB NVMe SSD.
> Target: A modern Electron/NT desktop messenger (`QQNT 9.9.36`) accidentally installed flat
> directly into a shared parent folder (`D:\Apps\QQ.exe`) alongside 37 other installed
> applications and 3 standalone tools.
> All personal account paths and custom folder names have been anonymized.

---

## Before vs. After (Verified Live Measurements)

| Metric | Before Boxing | After Boxing (`D:\Apps\QQ\`) | Verification |
|---|---|---|---|
| **Parent Folder Loose Files** | 53 loose files (50 app files + 3 unrelated tools) | **3 unrelated tools only** | 0 target residue in `D:\Apps\` |
| **Target Subfolder Completeness** | Scattered across `D:\Apps\` + `versions\` + `extension\` | **50 files + 2 dirs (`versions`, `extension`)** | Atomic same-volume NTFS move (<1s) |
| **Protected Sibling Integrity** | 37 sibling app dirs + 3 loose tools (40 total) | **40 / 40 identical (`Diff = 0`)** | Snapshotted before & compared after |
| **Uninstall Manifest (`Uninstall.xml`)** | 2,019 entries referencing `D:\Apps\` | **2,019 entries rewritten to `D:\Apps\QQ\`** | 0 stale refs, UTF-8 encoding preserved |
| **HKLM Install & Uninstall Keys** | `Install = D:\Apps`, `DisplayIcon = D:\Apps\QQ.exe,0` | **`D:\Apps\QQ` & `D:\Apps\QQ\QQ.exe,0`** | `.reg` backup exported beforehand |
| **HKCU URL Protocols (4 keys)** | `tencent`, `mqqapi`, `guild-notification`, `ntqq-notification` → `D:\Apps\versions\...` | **All 4 updated to `D:\Apps\QQ\versions\...`** | `.reg` backup exported beforehand |
| **Public & Start Menu `.lnk` (2)** | Target / WorkDir / Icon → `D:\Apps\QQ.exe` | **All pointed to `D:\Apps\QQ\QQ.exe`** | Original `.lnk` copied byte-for-byte |
| **Win11 Sparse Appx (`QQExtension`)** | `PackageExternalLocation = D:\Apps\extension` | **`D:\Apps\QQ\extension` (`Status = Ok`)** | Rebound via Remove-then-Add |
| **Windows Firewall Rules (4)** | `QQ`, `QQEX`, 2× miniapp runtime → `D:\Apps\...` | **All 4 updated to `D:\Apps\QQ\...`** | `Stale = 0, Updated = 4` |
| **Chat History & Login State** | `UserDataInfo.ini` → `D:\SocialMedia\...\Tencent Files` & `%APPDATA%\QQ` | **100% untouched & verified on cold launch** | Login & chat history intact |

---

## Three High-Leverage Real-World Pitfalls Caught During This Run

1. **Why Blindly Running `Uninstall.exe` Was Rejected**:
   `HKLM\...\Uninstall\QQ` listed `UninstallString = "D:\Apps\Uninstall.exe"`. Not only
   was `Uninstall.exe` already absent from the parent root, running a root-installed
   uninstaller inside a shared folder containing 37 sibling apps (VS Code, Git, security
   software, Miniconda, Obsidian) carries a severe `RMDir /r $INSTDIR` wipe risk.
   4-signal attribution (`Uninstall.xml` + Tencent Authenticode signatures + `16:18:38`
   same-second UCRT/VC++ DLL cluster + `versions/` & `extension/`) isolated all 52 target
   items with 100% precision.

2. **Win11 Sparse Appx `HRESULT 0x80073D0B` (`ERROR_PACKAGE_MOVE_FAILED`)**:
   Calling `Add-AppxPackage -Path "...\QQExtension.appx" -ExternalLocation "D:\Apps\QQ\extension" -ForceUpdateFromAnyVersion`
   directly over an existing registration bound to `D:\Apps\extension` failed with
   `0x80073D0B`. Switching to **Remove-then-Add** (`Remove-AppxPackage` → `Add-AppxPackage -ExternalLocation`)
   cleanly updated `StateRepository\Cache\PackageExternalLocation` to `D:\Apps\QQ\extension`
   with `Status = Ok`—and the exact same sequence was mirrored into `undo.ps1` so rollback
   never trips `0x80073D0B` either.

3. **Non-Interactive Agent Shell UAC & PowerShell 5.1 JSON Array Trap**:
   - Calling `Start-Process -Verb RunAs` directly from the agent's non-interactive shell
     failed with `InvalidOperationException: The request is not supported`. Splitting all
     elevated mutations (2 `HKLM` keys, 2 public `.lnk`, 4 Firewall rules) into **ONE**
     zero-nested-quote `.cmd` launcher (`new-admin-launcher.ps1`) completed cleanly in a
     single UAC click (`[ADMIN STEP OK]`).
   - Reading `neighbors_before.json` via `@(Get-Content ... | ConvertFrom-Json)` triggered
     PowerShell 5.1's nested 1-element array wrapping (`Count == 1` instead of `40`).
     Wrapping deserialization in `Read-JsonArraySafe` fixed both verification and rollback
     permanently.
