# Changelog

All notable changes to `windows-app-migrate` are documented in this file.
Every release explains **why** changes were made, not just what changed.

## [1.0.0] - 2026-12-02

### Why This Release Exists
A recurring Windows workstation hazard—installing a desktop application flat into a shared
parent directory without creating a subfolder—leaves dozens of `.exe`/`.dll` files and
runtime subtrees (`versions/`, `extension/`) intermingled with dozens of innocent sibling
applications. Neither blind uninstallation (`RMDir /r $INSTDIR` wipe risk) nor manual folder
dragging (which breaks registry pointers, URL protocols, public shortcuts, Firewall rules,
and Win11 Sparse Appx context menus) is safe.

This initial release abstracts a live, end-to-end verified Windows 11 boxing migration
(50 files + 2 directories boxed with 40/40 protected siblings untouched and 10/10 automated
checks passing) into a reusable, zero-hardcode Skill aligned with sibling repositories
`windows-storage-ops` and `windows-network-ops`.

### Added
- **Core Skill (`SKILL.md`)** and field manuals (`references/coupling-playbook.md`,
  `references/plan-schema.md`): 4-stage workflow, 4-signal ownership attribution, Tier 1/2/3
  safety classification, dual-switch authorization gate, and PowerShell 5.1 / Win11 blacklist.
- **Self-contained PowerShell 5.1 toolkit (`scripts/`)**:
  - `app-common.ps1`: `rstrtmgr.dll` Restart Manager handle probe, atomic same-volume /
    junction-safe cross-volume moves, BOM-preserving text rewrites, and `Read-JsonArraySafe`
    (prevents PowerShell 5.1 `ConvertFrom-Json` 1-element nested array wrapping).
  - `app-audit.ps1`: Read-only 4-signal ownership & full coupling auditor (uses native
    `reg.exe query` instead of slow `CLSID` loops).
  - `invoke-app-relocate.ps1`: Plan-driven Dry-Run / authorized execution engine with
    pre-generated `.reg`/`.lnk`/text backups, LIFO `undo.ps1`, Win11 Sparse Appx
    **Remove-then-Add** rebinding (avoids `HRESULT 0x80073D0B`), and split User/Admin planes.
  - `new-admin-launcher.ps1`: Zero-nested-quote UAC `.cmd` + UTF-8 BOM `.runner.ps1`
    launcher (auto-disables Console QuickEdit; solves non-interactive agent shell UAC refusal).
  - `verify-relocation.ps1`: Automated post-migration invariant gate.
  - `verify-skill.ps1` + `build_skill.py`: Full self-verification gate (including live
    sandbox Execute → Verify → LIFO Undo loop) and offline `.skill` package builder.
- **Repository & CI scaffolding**: Dual-language `README.md` / `README.en.md`,
  `examples/real-flat-app-case.md`, `.claude-plugin/marketplace.json`,
  `.github/workflows/ci.yml`, `tests/validate_frontmatter.py`, `tests/test-prompts.json`,
  and MIT `LICENSE`.
