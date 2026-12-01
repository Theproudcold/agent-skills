#!/usr/bin/env bash
# 个人技能仓库跨端幂等同步脚本。
#
# 职责：将本仓库 skills/<name> 分发到各 Agent 客户端技能目录（默认单跳 symlink）。
# 约束：
# - 严格兼容 macOS Bash 3.2 与 Linux。
# - 不触碰任何不在本仓库 skills/ 清单内的第三方或外部托管技能。
# - 遇到同名实体目录/文件时，未传 --backup-replace 一律拒绝覆盖，防止误删本地未备份改动。
# - 备份统一存放在 $HOME/.cache/agent-skills-backups/，严禁写入任何 skills/ 目录内部。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
SKILLS_ROOT="$REPO_ROOT/skills"
DEFAULT_TARGETS="agents,claude,codex,antigravity,gemini"
BACKUP_TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_BASE="$HOME/.cache/agent-skills-backups/$BACKUP_TIMESTAMP"

MODE="symlink"
TARGETS_CSV=""
EXPLICIT_TARGETS=0
BACKUP_REPLACE=0
UNINSTALL=0
DRY_RUN=0
SELECTED_SKILLS=""

CONFLICT_COUNT=0
ERROR_COUNT=0
CHANGED_COUNT=0
OK_COUNT=0
SKIP_COUNT=0

# 打印命令行用法说明
usage() {
  cat <<'EOF'
用法: ./scripts/sync.sh [选项]

将仓库 skills/ 下的技能幂等同步到各 Agent 客户端目录。

选项:
  --targets <csv>    指定同步目标（逗号分隔）。
                     默认: agents,claude,codex,antigravity,gemini
                     可选: cursor,opencode,dsh,workbuddy
  --skill <name>     仅同步指定技能（可多次传入）；不传则同步仓库内全部技能
  --mode <mode>      安装方式：symlink（默认，单跳软链）或 copy（实体拷贝）
  --backup-replace   遇到同名实体目录或旧拷贝时，先备份至 ~/.cache/agent-skills-backups/ 再替换
  --uninstall        仅移除目标目录中指向本仓库的软链（不删除其他技能或实体目录）
  --dry-run          仅预演拟执行操作，不做任何文件系统写入
  -h, --help         显示本帮助信息
EOF
}

# 将逗号分隔字符串按行输出，并去除空白项
split_csv() {
  printf '%s' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d'
}

# 根据目标标识返回对应的客户端 skills 目录路径
resolve_target_dir() {
  case "$1" in
    agents) printf '%s/.agents/skills' "$HOME" ;;
    claude) printf '%s/.claude/skills' "$HOME" ;;
    codex) printf '%s/.codex/skills' "$HOME" ;;
    antigravity) printf '%s/.gemini/config/skills' "$HOME" ;;
    gemini) printf '%s/.gemini/skills' "$HOME" ;;
    cursor) printf '%s/.cursor/skills' "$HOME" ;;
    opencode) printf '%s/.config/opencode/skills' "$HOME" ;;
    dsh) printf '%s/.dsh/skills' "$HOME" ;;
    workbuddy) printf '%s/.workbuddy/skills' "$HOME" ;;
    *) return 1 ;;
  esac
}

# 判断默认模式下目标客户端是否已在本机安装（显式指定 --targets 时不跳过）
is_target_detected() {
  case "$1" in
    agents) return 0 ;;
    claude) [ -d "$HOME/.claude" ] ;;
    codex) [ -d "$HOME/.codex" ] ;;
    antigravity) [ -d "$HOME/.gemini/config" ] || [ -d "$HOME/.gemini/antigravity" ] ;;
    gemini) [ -d "$HOME/.gemini" ] ;;
    cursor) [ -d "$HOME/.cursor" ] ;;
    opencode) [ -d "$HOME/.config/opencode" ] ;;
    dsh) [ -d "$HOME/.dsh" ] ;;
    workbuddy) [ -d "$HOME/.workbuddy" ] ;;
    *) return 1 ;;
  esac
}

# 校验单个技能名安全且在仓库中存在
validate_skill_name() {
  local name="$1"
  if [ -z "$name" ] || [ "$name" = "." ] || [ "$name" = ".." ]; then
    echo "错误: 非法技能名称 '$name'" >&2
    return 1
  fi
  case "$name" in
    */*|*..*)
      echo "错误: 技能名称不能包含路径分隔符或 '..': '$name'" >&2
      return 1
      ;;
  esac
  if [ ! -f "$SKILLS_ROOT/$name/SKILL.md" ]; then
    echo "错误: 仓库中未找到技能 '$name'（缺少 $SKILLS_ROOT/$name/SKILL.md）" >&2
    return 1
  fi
}

# 发现仓库内的全部合法技能名称（换行分隔）
discover_skills() {
  local dir
  if [ ! -d "$SKILLS_ROOT" ]; then
    return 0
  fi
  for dir in "$SKILLS_ROOT"/*; do
    if [ -d "$dir" ] && [ -f "$dir/SKILL.md" ]; then
      basename "$dir"
    fi
  done
}

# 备份冲突目标到独立缓存目录（绝不放在任何 skills/ 下）
backup_existing() {
  local target="$1"
  local skill="$2"
  local dest="$3"
  local backup_dest="$BACKUP_BASE/$target/$skill"
  local backup_parent
  backup_parent="$(dirname "$backup_dest")"

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "  [dry-run] 备份 $dest -> $backup_dest"
    return 0
  fi
  mkdir -p "$backup_parent"
  mv "$dest" "$backup_dest"
  printf '%s' "$backup_dest"
}

# 以 symlink 模式同步单个技能到目标目录
sync_skill_symlink() {
  local target="$1"
  local target_dir="$2"
  local skill="$3"
  local src="$SKILLS_ROOT/$skill"
  local dest="$target_dir/$skill"
  local cur backup_path

  if [ -L "$dest" ]; then
    cur="$(readlink "$dest")"
    if [ "$cur" = "$src" ] && [ -e "$dest" ]; then
      echo "OK (unchanged): $target/$skill -> $src"
      OK_COUNT=$((OK_COUNT + 1))
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "UPDATE (dry-run symlink): $target/$skill -> $src (当前: $cur)"
    else
      rm "$dest"
      ln -s "$src" "$dest"
      echo "UPDATED (symlink): $target/$skill -> $src (原指向: $cur)"
    fi
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    return 0
  fi

  if [ -e "$dest" ]; then
    if [ "$BACKUP_REPLACE" -ne 1 ]; then
      echo "CONFLICT: $dest 为实体目录或文件；拒绝覆盖（如确认替换请加 --backup-replace）" >&2
      CONFLICT_COUNT=$((CONFLICT_COUNT + 1))
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      backup_existing "$target" "$skill" "$dest"
      echo "REPLACE (dry-run symlink): $target/$skill -> $src"
    else
      backup_path="$(backup_existing "$target" "$skill" "$dest")"
      ln -s "$src" "$dest"
      echo "REPLACED (backed up): $target/$skill -> $src (备份: $backup_path)"
    fi
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    return 0
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "LINK (dry-run): $target/$skill -> $src"
  else
    ln -s "$src" "$dest"
    echo "LINKED: $target/$skill -> $src"
  fi
  CHANGED_COUNT=$((CHANGED_COUNT + 1))
}

# 以 copy 模式同步单个技能到目标目录（含内容一致性的幂等判断）
sync_skill_copy() {
  local target="$1"
  local target_dir="$2"
  local skill="$3"
  local src="$SKILLS_ROOT/$skill"
  local dest="$target_dir/$skill"
  local backup_path

  if [ -L "$dest" ]; then
    if [ "$BACKUP_REPLACE" -ne 1 ]; then
      echo "CONFLICT: $dest 当前为软链；copy 模式拒绝静默替换（请加 --backup-replace）" >&2
      CONFLICT_COUNT=$((CONFLICT_COUNT + 1))
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "REPLACE (dry-run copy): 移除软链 $dest 并拷贝 $src"
    else
      rm "$dest"
      cp -R "$src" "$dest"
      echo "REPLACED (symlink -> copy): $target/$skill"
    fi
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    return 0
  fi

  if [ -d "$dest" ]; then
    if diff -rq "$src" "$dest" >/dev/null 2>&1; then
      echo "OK (unchanged copy): $target/$skill"
      OK_COUNT=$((OK_COUNT + 1))
      return 0
    fi
    if [ "$BACKUP_REPLACE" -ne 1 ]; then
      echo "CONFLICT: $dest 与仓库内容存在差异；拒绝覆盖（请加 --backup-replace）" >&2
      CONFLICT_COUNT=$((CONFLICT_COUNT + 1))
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      backup_existing "$target" "$skill" "$dest"
      echo "REPLACE (dry-run copy): $target/$skill"
    else
      backup_path="$(backup_existing "$target" "$skill" "$dest")"
      cp -R "$src" "$dest"
      echo "REPLACED (backed up copy): $target/$skill (备份: $backup_path)"
    fi
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    return 0
  fi

  if [ -e "$dest" ]; then
    if [ "$BACKUP_REPLACE" -ne 1 ]; then
      echo "CONFLICT: $dest 为实体文件；拒绝覆盖（请加 --backup-replace）" >&2
      CONFLICT_COUNT=$((CONFLICT_COUNT + 1))
      return 0
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      backup_existing "$target" "$skill" "$dest"
      echo "REPLACE (dry-run copy): $target/$skill"
    else
      backup_path="$(backup_existing "$target" "$skill" "$dest")"
      cp -R "$src" "$dest"
      echo "REPLACED (backed up copy): $target/$skill (备份: $backup_path)"
    fi
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    return 0
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "COPY (dry-run): $src -> $dest"
  else
    cp -R "$src" "$dest"
    echo "COPIED: $target/$skill"
  fi
  CHANGED_COUNT=$((CHANGED_COUNT + 1))
}

# 卸载单个技能：仅删除指向本仓库 skills/ 的软链
uninstall_skill() {
  local target="$1"
  local target_dir="$2"
  local skill="$3"
  local dest="$target_dir/$skill"
  local cur

  if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
    return 0
  fi

  if [ -L "$dest" ]; then
    cur="$(readlink "$dest")"
    case "$cur" in
      "$SKILLS_ROOT"/*)
        if [ "$DRY_RUN" -eq 1 ]; then
          echo "UNINSTALL (dry-run): 移除软链 $dest -> $cur"
        else
          rm "$dest"
          echo "UNINSTALLED: $target/$skill (原指向: $cur)"
        fi
        CHANGED_COUNT=$((CHANGED_COUNT + 1))
        ;;
      *)
        echo "SKIP (external symlink): $dest -> $cur"
        SKIP_COUNT=$((SKIP_COUNT + 1))
        ;;
    esac
  else
    echo "SKIP (not repo symlink): $dest 为实体目录或文件，未移除"
    SKIP_COUNT=$((SKIP_COUNT + 1))
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --targets)
      if [ "$#" -lt 2 ]; then
        echo "错误: --targets 需要参数值" >&2
        exit 1
      fi
      TARGETS_CSV="$2"
      EXPLICIT_TARGETS=1
      shift 2
      ;;
    --skill)
      if [ "$#" -lt 2 ]; then
        echo "错误: --skill 需要参数值" >&2
        exit 1
      fi
      if [ -z "$SELECTED_SKILLS" ]; then
        SELECTED_SKILLS="$2"
      else
        SELECTED_SKILLS="$SELECTED_SKILLS
$2"
      fi
      shift 2
      ;;
    --mode)
      if [ "$#" -lt 2 ]; then
        echo "错误: --mode 需要参数值" >&2
        exit 1
      fi
      MODE="$2"
      shift 2
      ;;
    --backup-replace)
      BACKUP_REPLACE=1
      shift
      ;;
    --uninstall)
      UNINSTALL=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "错误: 未知参数 '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [ "$MODE" != "symlink" ] && [ "$MODE" != "copy" ]; then
  echo "错误: --mode 仅支持 symlink 或 copy（当前: '$MODE'）" >&2
  exit 1
fi

if [ -z "$TARGETS_CSV" ]; then
  TARGETS_CSV="$DEFAULT_TARGETS"
fi

if [ -z "$SELECTED_SKILLS" ]; then
  SELECTED_SKILLS="$(discover_skills)"
fi

if [ -z "$SELECTED_SKILLS" ]; then
  echo "错误: 未在 $SKILLS_ROOT 下发现任何包含 SKILL.md 的技能" >&2
  exit 1
fi

# 去重并校验全部待处理技能名
VALIDATED_SKILLS=""
while IFS= read -r skill; do
  [ -z "$skill" ] && continue
  validate_skill_name "$skill"
  case "
$VALIDATED_SKILLS
" in
    *"
$skill
"*) ;;
    *)
      if [ -z "$VALIDATED_SKILLS" ]; then
        VALIDATED_SKILLS="$skill"
      else
        VALIDATED_SKILLS="$VALIDATED_SKILLS
$skill"
      fi
      ;;
  esac
done <<EOF
$SELECTED_SKILLS
EOF

# 校验目标清单并逐一处理
TARGET_LIST="$(split_csv "$TARGETS_CSV")"
if [ -z "$TARGET_LIST" ]; then
  echo "错误: 目标列表为空" >&2
  exit 1
fi

while IFS= read -r target; do
  [ -z "$target" ] && continue
  if ! target_dir="$(resolve_target_dir "$target")"; then
    echo "错误: 未知目标 '$target'（支持: agents, claude, codex, antigravity, gemini, cursor, opencode, dsh, workbuddy）" >&2
    exit 1
  fi

  if [ "$UNINSTALL" -eq 1 ]; then
    if [ ! -d "$target_dir" ]; then
      echo "SKIP (missing dir): $target ($target_dir 不存在)"
      SKIP_COUNT=$((SKIP_COUNT + 1))
      continue
    fi
    while IFS= read -r skill; do
      [ -z "$skill" ] && continue
      uninstall_skill "$target" "$target_dir" "$skill"
    done <<EOF
$VALIDATED_SKILLS
EOF
    continue
  fi

  if [ "$EXPLICIT_TARGETS" -eq 0 ] && ! is_target_detected "$target"; then
    echo "SKIP (not installed): $target（未检测到客户端目录，显式同步请加 --targets $target）"
    SKIP_COUNT=$((SKIP_COUNT + 1))
    continue
  fi

  if [ ! -d "$target_dir" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      echo "MKDIR (dry-run): $target_dir"
    else
      mkdir -p "$target_dir"
    fi
  fi

  while IFS= read -r skill; do
    [ -z "$skill" ] && continue
    if [ "$MODE" = "symlink" ]; then
      sync_skill_symlink "$target" "$target_dir" "$skill"
    else
      sync_skill_copy "$target" "$target_dir" "$skill"
    fi
  done <<EOF
$VALIDATED_SKILLS
EOF
done <<EOF
$TARGET_LIST
EOF

echo "---"
echo "同步汇总: 变更=$CHANGED_COUNT 未变=$OK_COUNT 跳过=$SKIP_COUNT 冲突=$CONFLICT_COUNT 错误=$ERROR_COUNT"

if [ "$CONFLICT_COUNT" -gt 0 ] || [ "$ERROR_COUNT" -gt 0 ]; then
  exit 1
fi
