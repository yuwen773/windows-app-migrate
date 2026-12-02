<sub>🌐 <b>中文</b> · <a href="README.en.md">English</a></sub>

<div align="center">

# 应用无损迁徙大师 | windows-app-migrate

> *「装软件时少打一层子目录，几十个 DLL 直接散在公共软件目录下——不敢点卸载怕连带误杀 37 个邻居，直接拖文件夹又会把注册表、协议、快捷方式和 Win11 右键菜单全拖碎。」*

[![Agent Skills](https://img.shields.io/badge/Agent%20Skills-windows--app--migrate-blueviolet)](SKILL.md)
[![skills.sh](https://skills.sh/b/yuwen773/windows-app-migrate)](https://skills.sh/yuwen773/windows-app-migrate)
[![Windows CI](https://github.com/yuwen773/windows-app-migrate/actions/workflows/ci.yml/badge.svg)](https://github.com/yuwen773/windows-app-migrate/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-blue)](SKILL.md)
[![Runtime](https://img.shields.io/badge/Runtime-Antigravity%20%7C%20Claude%20Code%20%7C%20Codex%20%7C%20Cursor-10b981)](SKILL.md)
[![Zero API](https://img.shields.io/badge/API%20Key-Zero%20Required-brightgreen)](SKILL.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**面向 Windows 10/11 的应用归拢与无损迁徙 Skill：先只读四重归属取证与全链路耦合审计（进程/句柄锁/注册表/URL 协议/`.lnk`/Win11 稀疏 Appx/防火墙/用户数据边界），再按 Tier 1/2/3 分级决策，最后用默认 Dry-Run、权限分层（单次 UAC 启动器）、全量备份与 LIFO `undo.ps1` 一键回滚引擎安全归拢并逐项验收。**

[真实战绩](#真实战绩脱敏实测) · [快速开始](#快速开始) · [触发方式](#触发方式) · [它和同类有什么不同](#它和同类有什么不同) · [安全边界](#安全边界) · [验证与测试](#验证与测试)

</div>

---

<img src="assets/demo.gif" alt="windows-app-migrate live demo" width="100%" />
<sub>实机沙箱录制回放（四重归属只读体检 → 硬授权门拦截 → 原子装箱 + 清单/`.lnk` 重映射 + 邻居 `Diff=0` 验收 → LIFO Undo 100% 还原），可由 <a href="demo/capture-real-demo.ps1">demo/capture-real-demo.ps1</a> 与 <a href="demo/render_demo_gif.py">demo/render_demo_gif.py</a> 一键复现。</sub>

---

## 它解决什么问题

Windows 上最让人抓狂的目录灾难之一，就是**「裸装/散落安装（Flat / Root-Installed App）」**：安装软件时顺手选了 `D:\Apps\` 而忘了补一层 `\AppName`，结果几十个 `.dll`、`.exe` 和 `versions\`、`extension\` 直接散落在一堆其他已安装软件中间。

此时你进退两难：
- **不敢点原卸载器**：不少 NSIS/自定义卸载器会对 `$INSTDIR` 执行 `RMDir /r`，装在共享父目录里一旦运行，同级几十个无辜软件可能瞬间全灭；
- **不敢手工拖文件夹**：现代桌面应用耦合着 `HKLM/HKCU` 注册表、4 个自定义 URL 协议、公共目录 `.lnk` 快捷方式、防火墙规则，以及 **Win11 右键菜单 Sparse Appx 稀疏包（`PackageExternalLocation`）**——手工一拖全碎，甚至直接触发 `0x80073D0B`；
- **怕动了聊天记录与登录态**：分不清哪些是程序本体、哪些是无辜邻居、哪些是独立用户数据。

**应用无损迁徙大师**把这一整套经过真实 Windows 11 实战检验的工程闭环封进了 **只读四重归属取证 → Tier 1/2/3 策略选单 → Dry-Run / 全量备份 / 权限分层执行 / LIFO 回滚 → 自动化验收门** 中，**零 API Key、全原生 PowerShell 5.1**，与姊妹仓库 [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops)、[windows-network-ops](https://github.com/yuwen773/windows-network-ops) 共同构成 Windows 工作站运维三件套。

---

## 真实战绩（脱敏实测）

在一台 Windows 11 开发机上，对裸装在共享软件目录（同级混居 37 个其他已安装软件 + 3 个独立工具）中的现代 Electron/NT 桌面通讯应用（QQNT）跑完完整 4 阶段无损装箱闭环（完整脱敏过程见 [examples/real-flat-app-case.md](examples/real-flat-app-case.md)）：

| 实测维度 | 归拢前 | 归拢后（`D:\Apps\QQ\`） | 验收结果 |
|---|---|---|---|
| **父目录散落物** | 53 个散落文件 + 2 个散落子目录 | **50 个文件 + 2 个目录原子归拢**，仅余 3 个非目标工具 | **0 残留** |
| **保护邻居完整性** | 37 个邻居软件目录 + 3 个独立工具（共 40 项） | **40 / 40 完全一致（`Diff = 0`）** | 零误伤 |
| **安装清单路径** | `Uninstall.xml` 内 2,019 处旧路径 | **全部同步更新（保留 UTF-8 编码）** | 0 失效引用 |
| **注册表（HKLM + HKCU）** | 2 个 `HKLM` 键 + 4 个 `HKCU` URL 协议 | **6 键全部更新 + `.reg` 导出备份** | 全部 PASS |
| **公共快捷方式 & 防火墙** | 2 个公共 `.lnk` + 4 条防火墙规则 | **单次 UAC 启动器全部重映射 + `.lnk` 字节备份** | 全部 PASS |
| **Win11 稀疏 Appx** | `PackageExternalLocation` 绑定旧目录 | **Remove-then-Add 破 `0x80073D0B` 重绑新路径** | `Status = Ok` |
| **聊天记录与登录态** | 独立数据目录 + `%APPDATA%` | **零触碰，冷启动秒进，聊天记录完整可见** | 10/10 PASS |

---

## 快速开始

### 安装（跨 Agent Runtime 通用）

```bash
# 方式 1：通过 skills CLI 一行安装
npx skills add yuwen773/windows-app-migrate

# 方式 2：手动克隆到你的 Agent 全局或项目 Skills 目录
# Claude Code: ~/.claude/skills/windows-app-migrate
# Antigravity: ~/.gemini/config/skills/windows-app-migrate
# 项目通用:    .agents/skills/windows-app-migrate
git clone https://github.com/yuwen773/windows-app-migrate ~/.claude/skills/windows-app-migrate

# 方式 3：下载 release 里的 .skill 包（离线环境 / 内网分发）
# 把 windows-app-migrate.skill 解压到你的 Skills 目录即可
```

装完后，直接对你的 Agent 说这**第一句话**：

```text
我把软件直接装在了共享目录 D:\Apps\TargetApp.exe 下没建子目录，散落了一堆 DLL。先帮我只读审计归属和全链路耦合，别动任何文件，审完用选项让我选归拢方案。
```

---

## 触发方式

以下真实自然语言均可触发本 Skill：
- “我把 QQ 直接装到了 `D:\Apps\QQ.exe`，没建子目录散了一地 DLL，怎么安全归拢到子目录？”
- “这个软件装在公共根目录里，不敢点卸载怕把旁边软件一起删了，帮我审计一下”
- “把这个已安装的桌面软件完整、无缝迁移到 D 盘另一个目录，别丢聊天记录和配置”
- “迁移带 Win11 右键菜单 Appx 稀疏包的软件报 `0x80073D0B`，怎么正确重绑？”
- “先帮我做一次只读耦合体检，看看这个软件挂了哪些注册表、协议、快捷方式和防火墙规则”

---

## 工作流与交付物

| 阶段 | 核心能力 | 交互与产物 |
|---|---|---|
| **1. 只读归属与耦合审计** | `app-audit.ps1` 四重归属打分（清单 XML + PE 数字签名 + 同秒时间戳聚类 + 运行时目录指纹）+ 句柄锁（`rstrtmgr.dll`）+ `reg.exe` 极速扫描 + `.lnk` + Win11 Sparse Appx + 防火墙 + 服务/任务 | 清晰的 **目标清单 vs 保护邻居清单** + **Tier 1/2/3 分级结论**（**绝对零修改**） |
| **2. 分级策略决策** | 强制调用 **`AskUserQuestion` / `ask_question`** 选择策略：**A 原地装箱全链路重映射** / **B 原子隔离+官方重装** / **C Tier 3 硬拒搬** | 结构化 `relocate-plan.json`（含 `protectedNeighbors` 硬保护名单） |
| **3. 预演、备份与权限分层执行** | `invoke-app-relocate.ps1` 默认 `-DryRun` → 授权后 `-Execute -ConfirmedByUser`：先写全量备份与 `undo.ps1`，再跑用户态（原子移动 + 清单 + HKCU + Appx Remove-then-Add），最后把 HKLM/公共 `.lnk`/防火墙收进单次 UAC 启动器 `launch_admin_step.cmd` | `run.log` + `admin_step.log` + `.reg`/`.lnk` 备份 + **LIFO `undo.ps1`** |
| **4. 自动化验收门** | `verify-relocation.ps1` 自动校验邻居 `Diff == 0`、旧根零残留、目标完整性、注册表/`.lnk`/Appx/防火墙零过期引用与用户数据完好 | `PASS/FAIL` 全量校验报告 + 引导冷启动终验 |

---

## 它和同类有什么不同

| 维度 | 常见搬家脚本 / 软链工具 | 应用无损迁徙大师 (`windows-app-migrate`) |
|---|---|---|
| **裸装防误杀** | 建议直接卸载重装或手动勾选文件 | **四重证据精准归属** + `protectedNeighbors` 代码级硬护栏 + 迁移前后 `Diff == 0` 校验 |
| **Win11 稀疏包** | 直接忽略或强改 `StateRepository` / 覆盖安装撞 `0x80073D0B` | 原生 **Remove-then-Add** 重绑 `PackageExternalLocation`，并同步镜像到 `undo.ps1` |
| **权限与 UAC 体验** | 在非交互 Agent 终端里调 `RunAs` 报错或弹多次 UAC | **用户态/管理员态严格分离**，提权步骤合并为单次零嵌套引号 `.cmd` 启动器（自动禁 QuickEdit） |
| **无高危软链** | 动辄跨卷建 NTFS Junction 伪装旧路径 | **真实原子搬家 + 全链路指针重映射**，不给 Electron/自更新器埋 Junction 暗雷 |
| **可回滚深度** | 改坏注册表与 `.lnk` 无法复原 | 动手前即预生成 `.reg` 导出、`.lnk` 字节备份、邻居中位数快照与 **LIFO `undo.ps1`** |
| **高危软件护栏** | 什么软件都敢硬挪 | **Tier 3 硬拒搬**（杀软/驱动/Windows 服务/OS 系统目录），守住安全红线 |

---

## 安全边界

- **审计阶段绝对只读**：绝不在审计中移动文件、运行卸载器、修改注册表或重启服务；
- **代码级双开关授权门**：`invoke-app-relocate.ps1` 默认 `-DryRun`，不带 `-Execute -ConfirmedByUser` 拒绝执行（退出码 `2`）；确认式疑问句不视为授权；
- **邻居硬保护护栏**：任何命中 `protectedNeighbors` 的项进入移动列表会立即抛出异常中止；
- **Tier 3 硬拒搬**：检测到 Windows 服务、驱动、安全软件或系统目录时拒绝手工搬家；
- **独立用户数据零触碰**：聊天记录与 `%APPDATA%` 仅做只读边界校验，不未经单独授权擅自搬动。

---

## 文件结构

```text
windows-app-migrate/
├── SKILL.md                           # 总控指令：4 阶段工作流、安全铁律、Tier 分级与黑名单
├── README.md / README.en.md           # 中英双语说明与快速上手
├── CHANGELOG.md                       # 变更日志（写明"为什么改"）
├── LICENSE                            # MIT 许可证
├── .claude-plugin/marketplace.json    # Claude Code Plugin Marketplace 清单
├── .github/workflows/ci.yml           # Windows CI（AST + 隐私扫描 + 全链路沙箱回滚测试）+ Ubuntu 打包
├── assets/
│   └── demo.gif                       # 真实沙箱运行回放 GIF
├── demo/
│   ├── capture-real-demo.ps1          # 真实沙箱运行采集与脱敏脚本
│   ├── render_demo_gif.py             # GIF 渲染脚本（可复现）
│   └── captured_session.json          # 脱敏会话回放数据
├── references/
│   ├── coupling-playbook.md           # 四重归属打分、Tier 1/2/3 矩阵与 Win11/PS 5.1 踩坑手册
│   └── plan-schema.md                 # invoke-app-relocate.ps1 的完整 JSON Schema 与示例
├── scripts/
│   ├── app-common.ps1                 # 自包含共享原语（rstrtmgr.dll / 原子移动 / Read-JsonArraySafe 等）
│   ├── app-audit.ps1                  # 阶段 1：只读四重归属与全链路耦合审计器
│   ├── invoke-app-relocate.ps1        # 阶段 3：计划驱动可逆迁徙引擎（Dry-Run + 授权门 + 分层 UAC + Undo）
│   ├── new-admin-launcher.ps1         # 零嵌套引号单次 UAC 启动器生成器（UTF-8 BOM + 禁 QuickEdit）
│   ├── verify-relocation.ps1          # 阶段 4：自动化迁移后全链路验收门
│   ├── verify-skill.ps1               # Skill 自检套件（AST + 隐私 + 端到端沙箱执行与 LIFO 回滚）
│   └── build_skill.py                 # 校验并构建可离线分发的 .skill 包
├── examples/
│   └── real-flat-app-case.md          # 真实脱敏 Win11 裸装 QQNT 无损装箱全案
└── tests/
    ├── test-prompts.json              # 4 组自动化验收 Prompt 与断言标准
    └── validate_frontmatter.py        # 零依赖 frontmatter 校验器
```

---

## 验证与测试

一条命令跑完 Skill 全量自动化自检（含 **Auth Gate 拦截 → 邻居护栏拦截 → Dry-Run → 授权执行 → `verify-relocation.ps1` 校验 → LIFO `undo.ps1` 100% 还原** 的端到端隔离沙箱测试）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\verify-skill.ps1
```

验收用例清单见 [tests/test-prompts.json](tests/test-prompts.json)。

## 致谢

本 Skill 在设计过程中参考了社区 Windows 运维与软件迁移实践：[FreeMove](https://github.com/imDema/FreeMove)、[windows-cleanup](https://github.com/dragonknightk/windows-cleanup)、[windows-cleanup-optimize](https://github.com/hyt315/windows-cleanup-optimize) 以及姊妹项目 [windows-storage-ops](https://github.com/yuwen773/windows-storage-ops) 与 [windows-network-ops](https://github.com/yuwen773/windows-network-ops)。

## License

[MIT](LICENSE)

---

<div align="center">

*先取证，再护邻，有备份，可回滚 —— 让每一个误装散落的 Windows 应用都能体面、无损地归位。*

</div>
