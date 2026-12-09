#!/bin/bash

# ==============================================================================

# --- 脚本配置与路径计算 ---
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &> /dev/null && pwd)
ASSETS_DIR="$SCRIPT_DIR"
WORKSPACE_DIR=$(cd "$SCRIPT_DIR/.." && pwd)

# ==================== 新增的修复代码 (最小化修改) ====================
# 为了防止 "command not found" 错误，如果外部函数库不存在，
# 我们在这里定义两个简单的替代函数。
# 这样脚本就可以正常运行，而不会改变任何原有逻辑。
log_step() { echo -e "\n=== [步骤 $1]: $2 ==="; }
log_info() { echo "--> $1"; }
# =====================================================================


# --- 切换到工作目录 ---
cd "$WORKSPACE_DIR"

# ==================== (已移动到最前) 阶段 1: 初步清理与备份 ====================
log_step "1" "初步清理与备份"
[ -f "$ASSETS_DIR/update_workflow_index.sh" ] && bash "$ASSETS_DIR/update_workflow_index.sh"
[ -f "$ASSETS_DIR/backup_git_dirs.sh" ] && bash "$ASSETS_DIR/backup_git_dirs.sh"
[ -f "$ASSETS_DIR/backup_gitignores.sh" ] && bash "$ASSETS_DIR/backup_gitignores.sh"
find . -type d -name "hf_cache" -exec rm -rf {} +
rm -f ./ComfyUI/input/nfsw* 2>/dev/null || true
log_info "初步清理与备份完成。"
# =============================================================================


# 原有Git操作步骤保持不变
git config gc.auto 256
git gc --auto
cd /workspace

# ------------------------------------------------------------------------------
# 修复 ①：把 git_backup 挡在索引之外
# 本脚本会把所有 .gitignore 改名，过滤规则只能写进 .git/info/exclude
# （这个文件脚本不会碰），否则节点 .git 里的几百 MB pack 会被 add 进来。
# ------------------------------------------------------------------------------
grep -qx 'git_backup/' .git/info/exclude 2>/dev/null || echo 'git_backup/' >> .git/info/exclude

git add .

# ------------------------------------------------------------------------------
# 修复 ②：提交前体积检查
# 原版 from `git ls-files --stage` 读第三个字段当 size，那是 stage 号（恒为 0），
# 且该命令根本不输出文件大小，等于从未生效；另外检查必须在 git add 之后
# 才能看到本次新增的内容。远端单文件上限 256MiB，此处留 8MiB 余量按 248MiB 拦。
# ------------------------------------------------------------------------------
echo "检查暂存区是否有超过 248MiB 的文件..."
MAX_SIZE=$((248 * 1024 * 1024))

OVER=$(git diff --cached --name-only --diff-filter=ACMR -z | while IFS= read -r -d '' f; do
    sz=$(git cat-file -s ":$f" 2>/dev/null || echo 0)
    [ "$sz" -gt "$MAX_SIZE" ] && printf '%s\t%s\n' "$sz" "$f"
done)
if [ -n "$OVER" ]; then
    echo "错误：发现超过 248MiB 的文件，远端会拒绝推送："
    printf '%s\n' "$OVER" | awk -F'\t' '{printf "  %.0f MB  %s\n", $1/1048576, $2}'
    exit 1
fi

# ------------------------------------------------------------------------------
# 修复 ③：commit 无内容时如实说明；commit / push 失败必须中断，
# 不能让脚本静默走完并输出 Everything up-to-date 假装成功。
# ------------------------------------------------------------------------------
if git diff --cached --quiet; then
    log_info "没有需要提交的变更，跳过 commit。"
else
    git commit -m "同步更新" || { echo "错误：git commit 失败，终止。"; exit 1; }
fi

git push || { echo "错误：git push 失败，请检查上方输出。"; exit 1; }
