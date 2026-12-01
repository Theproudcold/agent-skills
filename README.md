# agent-skills

个人核心 Agent 工作流技能仓库，统一作为单一权威源（SSOT）管理，支持跨设备一键复用与自动体检。

## 收录技能

| 技能 | 核心用途 | 典型触发场景 |
| :--- | :--- | :--- |
| `deep-think` | 深度方案推演、第一性原理根因分析、二阶/三阶影响推演与逆向压测 | 复杂架构设计、多方案选型、疑难 Bug 反复未根治、讨论归拢重评 |
| `codebase-hygiene` | 低熵清理与新人认知成本审计、Git 历史包袱与慢 PR 诊断、Bug 复盘与信任倒金字塔防线沉淀 | 阶段性除债重构、清理冗余文档/脚本、排查合入卡点、返工根因沉淀 |
| `ux-polish` | 从产品经理与真实用户视角收束功能架构、输出 Mermaid 流程图并对 UI/UX 与文案去 AI 味 | 新功能交互范围收束、桌面/移动端页面评审、简化操作路径与文案 |

## 跨电脑复用

### 方式一：内置脚本直接同步（推荐，零额外依赖）

仅依赖 `git` 与系统自带 `bash`（兼容 macOS 与 Linux）：

```bash
git clone <your-repo-url> ~/Code/ai/agent-skills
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

### 方式二：通过 `npx skills` 安装（推送至 GitHub 后）

仓库遵循 `skills/<name>/SKILL.md` 开放目录规范，推送到 GitHub 后可直接使用：

```bash
npx skills add <owner>/<repo>
```

## 仓库结构与维护规范

```text
agent-skills/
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
2. `skills/` 内严禁硬编码 `/Users/...`、`/home/...` 或 `C:\Users\...` 等本机绝对路径。
3. 修改完成后执行 `./scripts/doctor.sh` 验证无 `[FAIL]` 再提交。
