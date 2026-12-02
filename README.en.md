<sub>🌐 <a href="README.md">中文</a> · <b>English</b></sub>

<div align="center">

# Windows App Migrate | windows-app-migrate

> *"One forgotten subfolder during install scatters 50 DLLs next to 37 innocent sibling apps—running the root uninstaller risks wiping them all, while dragging files breaks registry keys, URL protocols, shortcuts, and Win11 context-menu Sparse Appx packages."*

[![Agent Skills](https://img.shields.io/badge/Agent%20Skills-windows--app--migrate-blueviolet)](SKILL.md)
[![skills.sh](https://skills.sh/b/yuwen773/windows-app-migrate)](https://skills.sh/yuwen773/windows-app-migrate)
[![Windows CI](https://github.com/yuwen773/windows-app-migrate/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/windows-app-migrate/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-blue)](SKILL.md)
[![Runtime](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Claude%20Code%20%7C%20Codex%20%7C%20Cursor-10b981)](SKILL.md)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](SKILL.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Evidence-first Windows 10/11 application boxing & relocation skill: 4-signal read-only ownership attribution, full coupling audit (handles, registry, URL protocols, `.lnk`, Win11 Sparse Appx, Firewall), Tier 1/2/3 strategy gating, split-privilege execution with a single UAC launcher, and pre-generated LIFO `undo.ps1` rollback.**

[Real-World Case](#real-world-case-anonymized) · [Quick Start](#quick-start) · [Workflow](#workflow--deliverables) · [Safety Boundaries](#safety-boundaries) · [Verification](#verification--testing)

</div>

---

<img src="assets/demo.gif" alt="windows-app-migrate live demo" width="100%" />
<sub>Live isolated-sandbox replay (Read-Only 4-Signal Audit → Auth Gate Block → Atomic Boxing + Verification `Diff=0` → LIFO Undo Rollback), reproducible via <a href="demo/capture-real-demo.ps1">demo/capture-real-demo.ps1</a> and <a href="demo/render_demo_gif.py">demo/render_demo_gif.py</a>.</sub>

---

## What Problem It Solves

Accidentally installing a Windows app directly into a shared folder (e.g., `D:\Apps\TargetApp.exe` without a dedicated subfolder) creates a notorious trap:
- **Running the uninstaller in the shared root is dangerous**: many NSIS/custom uninstallers execute `RMDir /r $INSTDIR` and risk deleting dozens of innocent sibling apps.
- **Manually moving files breaks deep system hooks**: `HKLM/HKCU` install & uninstall keys, custom URL protocols (`HKCU\Software\Classes`), public `.lnk` shortcuts, Windows Firewall rules, and **Win11 Sparse Appx** File Explorer extensions (`PackageExternalLocation`, which throws `HRESULT 0x80073D0B` if overwritten directly).

**`windows-app-migrate`** solves this with **zero API keys and native PowerShell 5.1**, joining [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) and [windows-network-ops](https://github.com/yuwen773/windows-network-ops) as the Windows workstation operations trilogy.

---

## Real-World Case (Anonymized)

Full 4-stage boxing of a flat-installed modern Electron/NT desktop messenger sharing a parent folder with **37 sibling applications and 3 standalone tools** (full case in [examples/real-flat-app-case.md](examples/real-flat-app-case.md)):

| Verification Dimension | Result |
|---|---|
| **Atomic Boxing** | 50 scattered files + 2 runtime dirs (`versions`, `extension`) moved atomically in `<1s`, 0 residue left in parent root |
| **Protected Sibling Integrity** | **40 / 40 siblings identical (`Diff = 0`)** |
| **Manifest & Registry** | 2,019 manifest entries + 2 `HKLM` keys + 4 `HKCU` URL protocols rewritten with full `.reg` backups |
| **Win11 Sparse Appx** | Rebound `PackageExternalLocation` cleanly via **Remove-then-Add** (defeating `0x80073D0B`), `Status = Ok` |
| **Public `.lnk` & Firewall** | 2 public shortcuts + 4 firewall rules updated via a single elevated UAC launcher (`[ADMIN STEP OK]`) |
| **User Data & Cold Launch** | Independent chat history & `%APPDATA%` login state untouched; verified on live launch (**10 / 10 PASS**) |

---

## Quick Start

```bash
# Option 1: Install via skills CLI
npx skills add yuwen773/windows-app-migrate

# Option 2: Clone into your agent's skills directory
git clone https://github.com/yuwen773/windows-app-migrate ~/.claude/skills/windows-app-migrate

# Option 3: Offline / intranet install from release .skill archive
# Extract windows-app-migrate.skill into your agent's skills directory
```

First prompt to your agent:
```text
I accidentally installed an app flat into D:\Apps\TargetApp.exe alongside other apps. Run a read-only ownership and coupling audit first without modifying anything, then let me choose the relocation strategy.
```

---

## Workflow & Deliverables

1. **Stage 1 — Read-Only Attribution & Coupling Audit** (`scripts/app-audit.ps1`): 4-signal ownership scoring (Manifest XML + Authenticode signer + install timestamp cluster + runtime dirs), `rstrtmgr.dll` handle locks, fast `reg.exe` queries, `.lnk` discovery, Win11 Sparse Appx `PackageExternalLocation`, Firewall rules, Services/Tasks, and Tier 1/2/3 classification.
2. **Stage 2 — Interactive Strategy Gating**: Structured selection (`ask_question` / `AskUserQuestion`) between Strategy A (In-Place Boxing / Relocation + Full Remapping), Strategy B (Atomic Quarantine + Official Clean Reinstall), or Strategy C (Tier 3 Hard Refuse).
3. **Stage 3 — Dry-Run, Full Backup & Split-Privilege Execution** (`scripts/invoke-app-relocate.ps1` + `scripts/new-admin-launcher.ps1`): Default Dry-Run preview; explicit `-Execute -ConfirmedByUser` runs backups + pre-generated LIFO `undo.ps1` + User-mode moves/HKCU/Appx Remove-then-Add, then bundles `HKLM`/Public `.lnk`/Firewall into ONE UAC `.cmd` launcher.
4. **Stage 4 — Post-Migration Verification Gate** (`scripts/verify-relocation.ps1`): Automated assertions across neighbor integrity (`Diff == 0`), cleanliness, target completeness, registry, `.lnk`, Appx, Firewall, and untouched user data.

---

## Safety Boundaries

- Strictly read-only discovery; never invokes a root-installed uninstaller blindly.
- Dual-switch code authorization gate (`-Execute -ConfirmedByUser`; exits `2` otherwise).
- Hard-coded `protectedNeighbors` guard aborts immediately if any sibling is in the move list.
- Tier 3 hard refusal for antivirus/EDR, kernel drivers, Windows services, and OS directories.
- Full `.reg`, `.lnk`, text backups + LIFO `undo.ps1` generated **before** any mutation.

---

## Verification & Testing

Run the self-contained verification gate (AST, frontmatter, privacy scan, auth-gate block, neighbor-guard block, Dry-Run, sandbox execute, `verify-relocation.ps1`, and 100% LIFO `undo.ps1` rollback):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-skill.ps1
```

## Acknowledgements

Informed by community Windows app relocation and workstation ops tooling including [FreeMove](https://github.com/imDema/FreeMove), [windows-cleanup](https://github.com/dragonknightk/windows-cleanup), [windows-cleanup-optimize](https://github.com/hyt315/windows-cleanup-optimize), and sibling repositories [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) and [windows-network-ops](https://github.com/yuwen773/windows-network-ops).

## License

[MIT](LICENSE)
