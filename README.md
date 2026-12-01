# agent-skills

面向工程实战的 AI Agent 核心工作流技能集，遵循开放 Agent Skills 目录规范，支持通过 `npx skills` 一键安装或克隆后以单跳软链同步到多客户端复用。

## 收录技能

| 技能 | 核心用途 | 典型触发场景 |
| :--- | :--- | :--- |
| [deep-think](skills/deep-think/SKILL.md) | 深度方案推演、第一性原理根因分析、二阶/三阶影响推演与逆向压测 | 复杂架构设计、多方案选型、疑难 Bug 反复未根治、讨论归拢重评 |
| [codebase-hygiene](skills/codebase-hygiene/SKILL.md) | 低熵清理与新人认知成本审计、Git 历史包袱与慢 PR 诊断、Bug 复盘与信任倒金字塔防线沉淀 | 阶段性除债重构、清理冗余文档/脚本、排查合入卡点、返工根因沉淀 |
| [ux-polish](skills/ux-polish/SKILL.md) | 从产品经理与真实用户视角收束功能架构、输出 Mermaid 流程图并对 UI/UX 与文案去 AI 味 | 新功能交互范围收束、桌面/移动端页面评审、简化操作路径与文案 |

## 安装与多机复用

### 方式一：通过 `npx skills` 安装（免脚本）

```bash
npx skills add Theproudcold/agent-skills
```

### 方式二：克隆仓库并使用本地同步脚本（推荐跨机长期维护）

仅依赖 `git` 与系统自带 `bash`（兼容 macOS 与 Linux），修改仓库后在所有客户端实时生效：

```bash
git clone https://github.com/Theproudcold/agent-skills.git ~/Code/ai/agent-skills
cd ~/Code/ai/agent-skills
./scripts/sync.sh
./scripts/doctor.sh
```

常用参数说明：

- 仅预演不写入：`./scripts/sync.sh --dry-run`
- 仅同步指定客户端：`./scripts/sync.sh --targets claude,codex`（支持 `agents`、`claude`、`codex`、`antigravity`、`gemini`、`cursor`、`opencode`、`dsh`、`workbuddy`）
- 仅同步指定技能：`./scripts/sync.sh --skill deep-think`
- 遇到已有同名实体目录时先备份再替换：`./scripts/sync.sh --backup-replace`（备份存放于 `~/.cache/agent-skills-backups/`）
- 不支持软链的受限环境改用实体拷贝：`./scripts/sync.sh --mode copy`
- 卸载本仓库挂载的软链：`./scripts/sync.sh --uninstall`

默认目标映射：

- `agents`: `~/.agents/skills`
- `claude`: `~/.claude/skills`
- `codex`: `~/.codex/skills`
- `antigravity`: `~/.gemini/config/skills`（T3 Code 与 Antigravity 共用）
- `gemini`: `~/.gemini/skills`

## 使用示例

在支持对应技能触发语法或自动匹配的客户端中直接按场景调用：

- **方案推演与压测（`$deep-think`）**：在多方案权衡或重构前让 Agent 先重审问题定义、推演二三阶影响并做反对者压测。
- **除债与复盘沉淀（`codebase-hygiene`）**：阶段性大扫除、考古慢 PR 历史包袱，或复盘近期 Bug 并将根因下沉为静态检查。
- **产品收束与去 AI 味（`ux-polish`）**：评审页面或原型时剥离冗余说明、将开发术语改为直白操作文案并输出核心流程图。

## 仓库结构与维护规范

```text
agent-skills/
├── LICENSE
├── README.md
├── scripts/
│   ├── doctor.sh             # 只读静态检查与本机挂载健康检查
│   └── sync.sh               # 跨客户端幂等分发脚本
└── skills/
    ├── codebase-hygiene/
    │   └── SKILL.md
    ├── deep-think/
    │   └── SKILL.md
    └── ux-polish/
        └── SKILL.md
```

新增或修改技能时遵循以下约束：

1. 每个技能目录名必须与 `SKILL.md` frontmatter 中的 `name` 完全一致，且 `description` 非空。
2. 保持低熵体量：`SKILL.md` 建议控制在 100 行以内、`description` 建议控制在 500 字符以内，大段示例或反例按需拆分至同级 `references/`。
3. `skills/` 内严禁硬编码本机用户目录绝对路径（如 `/Users/...`、`/home/...`、`C:\Users\...`）。
4. 修改完成后执行 `./scripts/doctor.sh` 验证无 `[FAIL]`（含自动校验 `references/`、`scripts/`、`assets/` 本地文件引用存在性）再提交。

## 许可

本项目基于 [MIT License](LICENSE) 开源。
