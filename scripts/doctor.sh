#!/usr/bin/env bash
# 个人技能仓库只读静态体检脚本（确定性防线）。
#
# 职责：
# 1. 校验 skills/<name>/SKILL.md 的 frontmatter 合法性、目录名一致性、行数（<=100）与 description 长度（<=500 字符）。
# 2. 拦截 skills/ 下所有文本文件中的本机硬编码路径（/Users/、/home/、C:\Users\）。
# 3. 校验 SKILL.md 正文中引用的本地相对资源文件（references/、scripts/、assets/）真实存在。
# 4. 检查本机客户端目录的挂载健康度（断链、实体目录漂移、多跳/非本仓软链、未挂载）。
# 约束：完全只读；兼容 macOS Bash 3.2 与 Linux；存在任意 [FAIL] 时退出码非 0。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
SKILLS_ROOT="$REPO_ROOT/skills"
DEFAULT_TARGETS="agents,claude,codex,antigravity,gemini"

REPO_ONLY=0
TARGETS_CSV=""
EXPLICIT_TARGETS=0

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

# 打印命令行用法说明
usage() {
  cat <<'EOF'
用法: ./scripts/doctor.sh [选项]

对仓库技能做只读确定性校验，并检查本机客户端挂载状态。

选项:
  --repo-only        仅检查仓库自身内容与规范，跳过本机客户端目录挂载检查
  --targets <csv>    指定待检客户端目标（逗号分隔），默认检查已安装的默认目标
  -h, --help         显示本帮助信息
EOF
}

log_pass() {
  echo "[PASS] $1"
  PASS_COUNT=$((PASS_COUNT + 1))
}

log_warn() {
  echo "[WARN] $1"
  WARN_COUNT=$((WARN_COUNT + 1))
}

log_fail() {
  echo "[FAIL] $1"
  FAIL_COUNT=$((FAIL_COUNT + 1))
}

split_csv() {
  printf '%s' "$1" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d'
}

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

# 解析 SKILL.md 首个 YAML frontmatter 中的 name 与完整 description（兼容 > / >- / | / |- 多行文本）
# 输出格式：STATUS<TAB>NAME<TAB>DESC_TEXT（STATUS 为 OK、NO_FM 或 UNCLOSED_FM）
parse_frontmatter() {
  awk '
    function trim(s) {
      sub(/^[ \t\r]+/, "", s)
      sub(/[ \t\r]+$/, "", s)
      return s
    }
    function unquote(s) {
      s = trim(s)
      if ((substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") ||
          (substr(s, 1, 1) == "'"'"'" && substr(s, length(s), 1) == "'"'"'")) {
        s = substr(s, 2, length(s) - 2)
      }
      return trim(s)
    }
    function append_desc(piece) {
      piece = trim(piece)
      gsub(/\t/, " ", piece)
      if (piece == "") return
      if (desc_text == "") {
        desc_text = piece
      } else {
        desc_text = desc_text " " piece
      }
    }
    NR == 1 {
      sub(/^\357\273\277/, "")
      if (trim($0) == "---") {
        in_fm = 1
        next
      } else {
        print "NO_FM\t\t"
        exit 0
      }
    }
    in_fm {
      line = $0
      sub(/\r$/, "", line)
      if (trim(line) == "---") {
        closed = 1
        exit 0
      }
      if (in_desc_block) {
        if (line ~ /^[ \t]+/) {
          append_desc(line)
          next
        } else if (trim(line) == "") {
          next
        } else {
          in_desc_block = 0
        }
      }
      if (line ~ /^[A-Za-z0-9_-]+[ \t]*:/) {
        colon_pos = index(line, ":")
        key = trim(substr(line, 1, colon_pos - 1))
        val = trim(substr(line, colon_pos + 1))
        if (key == "name") {
          fm_name = unquote(val)
        } else if (key == "description") {
          if (val ~ /^[>|][+-]?[0-9]*$/ || val == "") {
            in_desc_block = 1
          } else {
            append_desc(unquote(val))
          }
        }
      }
    }
    END {
      if (!in_fm) exit 0
      if (!closed) {
        print "UNCLOSED_FM\t" fm_name "\t" desc_text
      } else {
        print "OK\t" fm_name "\t" desc_text
      }
    }
  ' "$1"
}

# 提取 SKILL.md 中非代码围栏块内的本地相对资源路径（references/、scripts/、assets/）
extract_local_refs() {
  awk '
    {
      line = $0
      sub(/\r$/, "", line)
      if (line ~ /^[ \t]*(```|~~~)/) {
        in_fence = !in_fence
        next
      }
      if (in_fence) next

      # 先去除 URL，避免将远程地址里的 /assets/ 或 /scripts/ 误判为本地文件引用
      gsub(/https?:\/\/[^[:space:])>"'\''\]]+/, "", line)

      while (match(line, /(references|scripts|assets)\/[A-Za-z0-9._\/-]+\.[A-Za-z0-9]+/)) {
        ref = substr(line, RSTART, RLENGTH)
        allow = 1
        if (RSTART > 1) {
          prev = substr(line, RSTART - 1, 1)
          if (prev ~ /[A-Za-z0-9_-]/) {
            allow = 0
          } else if (prev == "/" && (RSTART < 3 || substr(line, RSTART - 2, 2) != "./")) {
            allow = 0
          } else if (prev == "/" && RSTART >= 4 && substr(line, RSTART - 3, 1) ~ /[A-Za-z0-9._-]/) {
            allow = 0
          }
        }
        if (allow && index(ref, "..") == 0 && !seen[ref]++) {
          print ref
        }
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo-only)
      REPO_ONLY=1
      shift
      ;;
    --targets)
      if [ "$#" -lt 2 ]; then
        echo "错误: --targets 需要参数值" >&2
        exit 1
      fi
      TARGETS_CSV="$2"
      EXPLICIT_TARGETS=1
      shift 2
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

echo "=== 1. 仓库 Frontmatter 与体量校验 ==="
SKILL_LIST=""
if [ ! -d "$SKILLS_ROOT" ]; then
  log_fail "缺少技能目录: $SKILLS_ROOT"
else
  for dir in "$SKILLS_ROOT"/*; do
    [ -e "$dir" ] || continue
    if [ ! -d "$dir" ]; then
      log_warn "忽略非目录条目: $dir"
      continue
    fi
    skill="$(basename "$dir")"
    skill_md="$dir/SKILL.md"
    if [ ! -f "$skill_md" ]; then
      log_fail "技能 '$skill' 缺少 SKILL.md"
      continue
    fi

    parsed="$(parse_frontmatter "$skill_md")"
    fm_status="$(printf '%s\n' "$parsed" | awk -F'\t' '{print $1}')"
    fm_name="$(printf '%s\n' "$parsed" | awk -F'\t' '{print $2}')"
    fm_desc="$(printf '%s\n' "$parsed" | awk -F'\t' '{print $3}')"

    if [ "$fm_status" != "OK" ]; then
      log_fail "技能 '$skill' 的 SKILL.md 缺少合法 YAML frontmatter（状态: $fm_status）"
      continue
    fi
    if [ -z "$fm_name" ]; then
      log_fail "技能 '$skill' 的 frontmatter 缺少 name 字段"
      continue
    fi
    if [ "$fm_name" != "$skill" ]; then
      log_fail "技能目录名 '$skill' 与 frontmatter name '$fm_name' 不一致"
      continue
    fi
    if [ -z "$fm_desc" ]; then
      log_fail "技能 '$skill' 的 frontmatter description 为空"
      continue
    fi

    line_count="$(wc -l < "$skill_md" | tr -d '[:space:]')"
    desc_len="$(printf '%s' "$fm_desc" | wc -m | tr -d '[:space:]')"

    if [ "$line_count" -gt 100 ]; then
      log_warn "技能 '$skill' 的 SKILL.md 共 ${line_count} 行（超过 100 行，建议将大段模板/反例拆至 references/）"
    fi
    if [ "$desc_len" -gt 500 ]; then
      log_warn "技能 '$skill' 的 description 共 ${desc_len} 字符（超过 500 字符，建议精简以防全局上下文膨胀）"
    fi

    log_pass "frontmatter 校验通过: $skill (${line_count} 行, description ${desc_len} 字符)"
    if [ -z "$SKILL_LIST" ]; then
      SKILL_LIST="$skill"
    else
      SKILL_LIST="$SKILL_LIST
$skill"
    fi
  done
fi

if [ -z "$SKILL_LIST" ]; then
  log_fail "未发现任何通过校验的技能目录"
fi

echo ""
echo "=== 2. 本机硬编码路径禁令扫描 ==="
PATH_HITS=""
if [ -d "$SKILLS_ROOT" ]; then
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    hits="$(grep -InE '(/Users/|/home/|[Cc]:[/\\]Users[/\\])' "$f" || true)"
    if [ -n "$hits" ]; then
      if [ -z "$PATH_HITS" ]; then
        PATH_HITS="$f:$hits"
      else
        PATH_HITS="$PATH_HITS
$f:$hits"
      fi
    fi
  done <<EOF
$(find "$SKILLS_ROOT" -type f ! -name '.DS_Store' | sort)
EOF
fi

if [ -n "$PATH_HITS" ]; then
  log_fail "检测到用户主目录硬编码路径:"
  printf '%s\n' "$PATH_HITS"
else
  log_pass "skills/ 下无用户主目录硬编码路径"
fi

echo ""
echo "=== 3. 本地资源引用存在性校验 ==="
if [ -n "$SKILL_LIST" ]; then
  while IFS= read -r skill; do
    [ -z "$skill" ] && continue
    skill_md="$SKILLS_ROOT/$skill/SKILL.md"
    missing_refs=""
    refs="$(extract_local_refs "$skill_md")"
    if [ -n "$refs" ]; then
      while IFS= read -r ref; do
        [ -z "$ref" ] && continue
        if [ ! -e "$SKILLS_ROOT/$skill/$ref" ]; then
          log_fail "技能 '$skill' 引用了不存在的本地文件: $ref"
          missing_refs=1
        fi
      done <<EOF
$refs
EOF
    fi
    if [ -z "$missing_refs" ]; then
      log_pass "本地资源引用校验通过: $skill"
    fi
  done <<EOF
$SKILL_LIST
EOF
fi

if [ "$REPO_ONLY" -eq 0 ] && [ -n "$SKILL_LIST" ]; then
  echo ""
  echo "=== 4. 本机客户端挂载检查 ==="
  if [ -z "$TARGETS_CSV" ]; then
    TARGETS_CSV="$DEFAULT_TARGETS"
  fi

  while IFS= read -r target; do
    [ -z "$target" ] && continue
    if ! target_dir="$(resolve_target_dir "$target")"; then
      log_fail "未知目标 '$target'"
      continue
    fi

    if [ "$EXPLICIT_TARGETS" -eq 0 ] && ! is_target_detected "$target"; then
      echo "[INFO] 跳过未安装目标: $target ($target_dir)"
      continue
    fi

    while IFS= read -r skill; do
      [ -z "$skill" ] && continue
      expected="$SKILLS_ROOT/$skill"
      dest="$target_dir/$skill"

      if [ -L "$dest" ]; then
        cur="$(readlink "$dest")"
        if [ ! -e "$dest" ]; then
          log_fail "$target/$skill 为断链（指向不存在的路径: $cur）"
        elif [ "$cur" = "$expected" ]; then
          log_pass "$target/$skill -> $expected"
        else
          log_warn "$target/$skill 指向非仓库路径: $cur（建议执行 ./scripts/sync.sh）"
        fi
      elif [ -e "$dest" ]; then
        log_warn "$target/$skill 为实体目录/文件（存在漂移风险，建议执行 ./scripts/sync.sh --backup-replace）"
      else
        log_warn "$target/$skill 尚未挂载（建议执行 ./scripts/sync.sh）"
      fi
    done <<EOF
$SKILL_LIST
EOF
  done <<EOF
$(split_csv "$TARGETS_CSV")
EOF
fi

echo ""
echo "=== 体检汇总 ==="
echo "PASS=$PASS_COUNT WARN=$WARN_COUNT FAIL=$FAIL_COUNT"

if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
