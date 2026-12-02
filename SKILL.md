---
name: windows-app-migrate
description: >-
  应用无损迁徙大师 (Windows App Migrate) — Evidence-first Windows 10/11 app auditor,
  flat/root-installed app boxer, and reversible pointer-remapping relocator. Use when a
  Windows app was installed flat into a shared folder without a subfolder (scattering
  .exe/.dll files beside sibling apps) or needs safe relocation. Workflow: (1) read-only
  4-signal ownership attribution & coupling audit (rstrtmgr.dll locks, HKLM/HKCU registry,
  URL protocols, .lnk, Win11 Sparse Appx ExternalLocation, Firewall, user data), (2) Tier
  1/2/3 choice via AskUserQuestion/ask_question, (3) Dry-Run, backup, split-privilege
  execution with single UAC launcher & LIFO undo.ps1, (4) automated verification.
  Triggers: 迁移应用, 应用散落在根目录, 软件没建子目录, 无损搬迁软件, 应用归拢装箱,
  relocate Windows app, flat-installed app, box scattered exe dll.
  Do NOT use when targeting Linux/macOS, kernel drivers/antivirus, or OS system folders.
---

# Windows App Migrate — 应用无损迁徙大师

An evidence-first, verification-gated Windows 10/11 skill for safely boxing
**flat/root-installed applications** (apps accidentally installed directly into a shared
folder like `D:\Apps\` alongside sibling software) and relocating eligible desktop apps
with **zero neighbor damage, full pointer remapping, and automatic LIFO rollback**.

---

## Core Safety & Interaction Rules (Non-Negotiable)

1. **NEVER Run a Root-Installed Uninstaller Blindly**:
   When an app's `UninstallString` points to a shared parent folder (e.g., `D:\Apps\Uninstall.exe`),
   never execute it blindly—many NSIS/custom uninstallers run `RMDir /r $INSTDIR` and wipe
   every innocent sibling app in the parent directory.
2. **Read-Only Attribution & Coupling Audit First**:
   Always run [app-audit.ps1](./scripts/app-audit.ps1) before proposing or touching anything.
   Separate target-owned items from **Protected Neighbors** using 4-signal evidence
   (manifest XML/DAT, Authenticode signer, same-second install timestamp cluster, runtime
   structure). Never mutate files, registry, shortcuts, or Appx during discovery.
3. **Mandatory `AskUserQuestion` Checkpoints & Dual-Switch Authorization Gate**:
   - Use the host runtime's structured choice tool (`ask_question` / `AskUserQuestion`) to
     confirm target directory, migration strategy (Tier 1/2/3), and execution approval.
   - Always preview via default **Dry-Run** first; execute mutations ONLY via
     [invoke-app-relocate.ps1](./scripts/invoke-app-relocate.ps1) with `-Execute -ConfirmedByUser`
     after explicit imperative approval. Confirming questions ("这样就行了吧？") are NOT authorization.
4. **Split Privilege Planes & Single UAC Launcher**:
   - Execute backups, atomic file moves, manifest updates, `HKCU` updates, and Win11 Sparse
     Appx rebinds in **user mode** first.
   - Package all `HKLM`, public `.lnk`, and Windows Firewall updates into **ONE** elevated
     script launched via [new-admin-launcher.ps1](./scripts/new-admin-launcher.ps1). Never
     rely on calling `Start-Process -Verb RunAs` directly inside a non-interactive agent shell.
5. **Pre-Generated Full Backup & LIFO Rollback**:
   Before moving a single byte, snapshot Protected Neighbors, export all targeted registry
   keys (`.reg`), copy `.lnk` files byte-for-byte, back up modified manifests/configs, and
   generate `undo.ps1` + `undo_admin.ps1` under `%LOCALAPPDATA%\windows-app-migrate\runs\<ts>_<name>\`.

---

## End-to-End 4-Stage Workflow

Resolve `<SKILL_DIR>` to the directory containing this `SKILL.md`.

### Stage 1: Read-Only Attribution & Coupling Audit
1. Load [coupling-playbook.md](./references/coupling-playbook.md) for the 4-signal
   attribution rubric, Tier 1/2/3 classification rules, and Win11 Sparse Appx mechanics.
2. Run [app-audit.ps1](./scripts/app-audit.ps1) against the target executable or directory:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\app-audit.ps1" -TargetExe "D:\Apps\TargetApp.exe"
   ```
   Collects read-only:
   - **Ownership Attribution**: Manifest files (`Uninstall.xml`, `unins*.dat`), PE Authenticode
     signatures, same-second runtime DLL timestamp clusters, and **Protected Neighbor list**.
   - **Locks & Processes**: Running processes under source path + OS file-handle lockers via
     Windows Restart Manager (`rstrtmgr.dll`).
   - **Full Coupling Map**: `HKLM`/`HKCU` Uninstall, Run, App Paths, URL protocols
     (`HKCU\Software\Classes`), Desktop/StartMenu/TaskBar `.lnk` shortcuts, Win11 Sparse Appx
     (`PackageExternalLocation`), Windows Firewall rules, Scheduled Tasks, Services, and
     independent User Data directory boundaries.
3. Classify into **Tier 1 / Tier 2 / Tier 3** and STOP—present findings and ask the user
   which strategy and destination directory to use via `AskUserQuestion`.

### Stage 2: Strategy Routing & Relocation Plan
- **Tier 1 (Portable / Low-Coupling)** & **Tier 2 (Standard/Modern GUI + Protocols/Sparse Appx)**:
  - **Strategy A — In-Place Boxing / Relocation + Full Pointer Remapping**: Build a JSON plan
    per [plan-schema.md](./references/plan-schema.md) covering exact whitelisted items,
    neighbor guards, manifest rewrites, `HKCU`/`HKLM` keys, `.lnk` targets, Sparse Appx
    rebinds, and Firewall rules.
  - **Strategy B — Atomic Quarantine + Official Clean Reinstall**: Atomically quarantine
    whitelisted scattered items into `_quarantine_<app>_<ts>` (zero neighbor risk, bypassing
    dangerous root uninstallers), protect independent user data, then let the official
    installer build a fresh subfolder install.
- **Tier 3 (Kernel Drivers / Antivirus / Security Services / Deep MSI)**:
  - **Strategy C — Hard Refuse**: Never move files manually; output safe official
    uninstall + reinstall guidance.

### Stage 3: Dry-Run Preview & Split-Privilege Reversible Execution
1. Run [invoke-app-relocate.ps1](./scripts/invoke-app-relocate.ps1) in default **Dry-Run**
   mode first and present the exact action summary + backup path + UAC notice via `AskUserQuestion`:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\invoke-app-relocate.ps1" -PlanPath .\relocate-plan.json
   ```
2. Only after explicit user approval, run with `-Execute -ConfirmedByUser`:
   - User-mode step runs immediately: snapshots neighbors, exports `.reg` + `.lnk` backups,
     writes LIFO `undo.ps1`, performs atomic same-volume move (`[System.IO.File/Directory]::Move`)
     or junction-safe cross-volume move (`robocopy /E /MOVE /XJ`), updates manifest/text paths,
     updates `HKCU` keys, and rebinds Win11 Sparse Appx packages via **Remove-then-Add**
     (`Remove-AppxPackage` → `Add-AppxPackage -ExternalLocation`) to avoid `0x80073D0B`.
   - If admin actions (`HKLM`, public `.lnk`, Firewall) are present and the shell is non-admin,
     generates a single zero-nested-quote UAC `.cmd` launcher (`launch_admin_step.cmd`) and
     hands its exact path to the user to run once.

### Stage 4: Automated Post-Migration Verification & Cold-Launch Test
1. Run [verify-relocation.ps1](./scripts/verify-relocation.ps1) against the run directory:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File "<SKILL_DIR>\scripts\verify-relocation.ps1" -RunDir "<RUN_DIR>"
   ```
   Verifies `Protected Neighbors Diff == 0`, zero target residue in old root, target
   completeness, zero stale refs across manifest/HKLM/HKCU/`.lnk`/Appx/Firewall, and user
   data intact.
2. Ask the user to cold-launch the app from its updated shortcut to confirm login state,
   user data, and context menu integration. Keep `undo.ps1` intact until verified.

---

## Anti-Pattern Blacklist (Never Do These)

- Never run a flat/root-installed `Uninstall.exe` inside a shared parent directory without verifying it cannot recursively delete sibling apps.
- Never move files with raw PowerShell `Move-Item` on large same-volume dirs (partial-splits on locks) or `robocopy` without `/XJ` (traverses Junctions).
- Never call `Add-AppxPackage -ExternalLocation <newPath>` directly over an existing Sparse Package—it fails with `0x80073D0B` (`ERROR_PACKAGE_MOVE_FAILED`); always `Remove-AppxPackage` first, then `Add-AppxPackage -ExternalLocation`, and mirror that exact sequence in `undo.ps1`.
- Never write generated `.ps1` scripts containing non-ASCII paths without UTF-8 BOM (PowerShell 5.1 misreads BOM-less `.ps1` as ANSI/GBK on zh-CN Windows).
- Never wrap `ConvertFrom-Json` directly as `@(Get-Content ... | ConvertFrom-Json)` in PowerShell 5.1—use `Read-JsonArraySafe` (`@((... | ConvertFrom-Json))`) to prevent nested 1-element array collapse.
- Never scan `HKLM:\SOFTWARE\Classes\CLSID` via PowerShell `Get-ChildItem`/`Get-ItemProperty` loops (30–60s stall); use native `reg.exe query ... /s /f ... /d`.
- Never assume `Start-Process -Verb RunAs` works inside non-interactive agent subshells; generate a `.cmd` launcher via [new-admin-launcher.ps1](./scripts/new-admin-launcher.ps1).
- Never relocate Electron/GUI apps via cross-volume NTFS Junction hacks or touch independent chat/user data directories without separate explicit consent.

## Self-Verification Gate

After modifying any file in this skill, run [verify-skill.ps1](./scripts/verify-skill.ps1)
(frontmatter, PS 5.1 AST, zero-hardcode/privacy scan, auth-gate + full sandbox execute &
LIFO undo test) before keeping changes.
