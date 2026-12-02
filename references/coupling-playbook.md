# Windows Application Coupling Playbook & Edge-Case Field Manual

Use this reference during Stage 1 (attribution & coupling audit) and Stage 2 (strategy
selection) to classify Windows 10/11 apps accurately and avoid the classic traps that
break desktop apps or wipe sibling software.

---

## 1. The 4-Signal Ownership Attribution Rubric

When an application was installed flat into a shared parent folder (e.g., `D:\Apps\TargetApp.exe`
alongside 30+ sibling app directories), **never guess by filename alone**. Cross-check
four independent signals:

| Signal | Source | Confidence | What It Catches |
|---|---|---:|---|
| **1. Install/Uninstall Manifest** | `Uninstall.xml`, Inno `unins*.dat`, MSI component list | **+100** | Authoritative list of files, subdirectories, and registry keys laid down by the installer. |
| **2. PE Authenticode Signature** | `Get-AuthenticodeSignature` on `.exe`/`.dll` | **+60** | Vendor-signed binaries (e.g., `TargetApp.exe`, shell extension DLLs) belonging to the same publisher. |
| **3. Install Timestamp Cluster** | `LastWriteTime` within ±120s of `TargetExe` | **+40** | Redistributable Microsoft VC++/UCRT DLLs (`api-ms-win-core-*.dll`, `vcruntime140.dll`, `ucrtbase.dll`) unpacked in the exact same second as the target app. |
| **4. Runtime Directory Fingerprint** | Top-level `versions/`, `extension/`, `resources/`, `locales/` matching timestamp cluster | **+50** | Framework subtrees (Electron / QQNT / Chromium) unpacked beside the launcher EXE. |

**Neighbor Protection Rule**:
- Items scoring `< 60` are NEVER auto-added to the move list.
- Items scoring `30–59` are flagged `Ambiguous (Review)` for explicit human confirmation.
- All other sibling files and directories in the parent folder are locked as **Protected Neighbors**, snapshotted in `neighbors_before.json`, guarded in code (hard abort if any appears in the move list), and verified `Diff == 0` after execution.

---

## 2. Tier 1 / Tier 2 / Tier 3 Classification Matrix

| Tier | Profile | Recommended Strategy |
|---|---|---|
| **Tier 1: Portable / Low-Coupling** | Portable tools, unzipped utilities, zero services/Appx, minimal or user-only `.lnk` / HKCU refs. | **Strategy A (In-Place Boxing / Relocation)** — Atomic move + `.lnk`/config/HKCU remap + `undo.ps1`. |
| **Tier 2: Standard & Modern GUI** | Electron / Win32 desktop apps with Uninstall keys, `HKCU\Software\Classes` URL protocols, Public `.lnk`, Firewall rules, and/or **Win11 Sparse Appx** context menus. | **Strategy A (Full Pointer Remapping)** if preserving exact version/state, OR **Strategy B (Atomic Quarantine + Official Clean Reinstall)** if the original uninstaller is missing/broken or multi-GB old versions should be purged cleanly. |
| **Tier 3: Hard Refuse** | Antivirus / EDR suites, kernel drivers, active Windows services (`Win32_Service`), Windows Store full MSIX (`WindowsApps`), OS system components. | **Strategy C (Refuse Manual Move)** — Never move files; guide the user through official vendor uninstall + clean reinstall. |

---

## 3. Battle-Tested Windows 10/11 Pitfalls (Real-World Lessons)

### 3.1 The Root-Installed Uninstaller Hazard (`RMDir /r $INSTDIR`)
If `HKLM\...\Uninstall\<App>\UninstallString` points directly to a shared parent folder
(e.g., `"D:\Apps\Uninstall.exe"`), **NEVER click or run it blindly**. Many NSIS and custom
uninstallers execute `RMDir /r $INSTDIR` and will wipe innocent sibling applications in
`D:\Apps\`. Even when a manifest like `Uninstall.xml` exists, prefer atomic boxing or
whitelisted quarantine over invoking an untrusted root uninstaller.

### 3.2 Win11 Sparse Appx Package `0x80073D0B` (`ERROR_PACKAGE_MOVE_FAILED`)
Modern Windows 11 apps register File Explorer context menus using **Sparse Appx Packages**
(`uap10:AllowExternalContent=true`) whose `PackageExternalLocation` is stored in
`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModel\StateRepository\Cache\PackageExternalLocation`
(protected by System/TrustedInstaller ACLs—never edit this registry tree directly!).

- **What fails**: Running `Add-AppxPackage -Path <new.appx> -ExternalLocation <newDir> -ForceUpdateFromAnyVersion`
  while the same package is still registered to `<oldDir>` fails with **`HRESULT 0x80073D0B`**
  (*package already installed with a different external location*).
- **Exact working pattern**:
  1. `Remove-AppxPackage -Package <PackageFullName>` (user-mode, no UAC needed)
  2. `Add-AppxPackage -Path <new.appx> -ExternalLocation <newDir>`
  3. Verify `StateRepository\Cache\PackageExternalLocation` now points to `<newDir>` and `Status == Ok`.
  4. **Mirror the exact Remove-then-Add sequence in `undo.ps1`**, or rollback will also fail with `0x80073D0B`!

### 3.3 Non-Interactive Agent Shell Cannot Trigger UAC (`Start-Process -Verb RunAs`)
Inside AI agent subprocess terminals, `Start-Process powershell.exe -Verb RunAs` often
throws `InvalidOperationException: The request is not supported`.
- **Solution**: Split User-mode actions from Admin actions (`HKLM`, `C:\Users\Public\Desktop`,
  `C:\ProgramData\Microsoft\Windows\Start Menu`, Windows Firewall). Run User-mode actions
  first, then package all Admin actions into **ONE** `admin_step.ps1` wrapped by
  [new-admin-launcher.ps1](../scripts/new-admin-launcher.ps1) (`launch_admin_step.cmd`),
  which disables QuickEdit and lets the user approve a single UAC prompt cleanly via `Win+R`.

### 3.4 PowerShell 5.1 Engineering Traps
- **`ConvertFrom-Json` array wrapping**: In PowerShell 5.1, `@(Get-Content file.json -Raw | ConvertFrom-Json)`
  wraps a JSON array inside a 1-element outer array (`Count == 1`)! Always use
  `Read-JsonArraySafe` from [app-common.ps1](../scripts/app-common.ps1).
- **UTF-8 BOM on generated `.ps1` files**: PowerShell 5.1 reads BOM-less `.ps1` scripts
  using the OS ANSI code page (GBK on zh-CN Windows), corrupting localized paths (e.g.,
  localized Start Menu folder names). Always write generated `.ps1` files with `Write-Utf8Bom`.
- **Fast registry search**: Avoid `Get-ChildItem HKLM:\SOFTWARE\Classes\CLSID` + `Get-ItemProperty`
  loops (30–60s stall); use native `reg.exe query <root> /s /f "<pattern>" /d`.
- **Separate User Data**: Chat histories, local databases, and `%APPDATA%` login states
  usually live outside the install folder (e.g., `UserDataInfo.ini` → `D:\SocialMedia\...`).
  Verify they contain zero hardcoded references to the old install path and leave them untouched.
