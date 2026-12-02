# csw 模型供应商切换 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把 `~/.claude_env` 手工注释切换改造成 `~/.claude/providers/` 一家一文件 + `current` 符号链接 + `csw` 函数（fzf 交互／直传／补全），本机与远程 ubuntu 同批迁移

**Architecture:** 凭证文件全部移出仓库、按供应商拆分；`csw` 函数放仓库 `zsh/csw.zsh`（Mac 与远程共用一份代码），只改 `current` 链接指向并在当前 shell 立即 unset 旧变量 + source 新文件；zshrc／install.sh／README／remote-server.md 四处联动改路径

**Tech Stack:** zsh（函数 + compdef 补全 + 参数展开）、fzf 0.57、awk（一次性迁移拆块）、ssh（远程迁移）

**Spec:** `docs/superpowers/specs/2026-12-02-csw-provider-switch-design.md`

## Global Constraints

- token 绝不出现于：终端输出、fzf 预览、切换确认信息、仓库文件、git 历史（预览过滤 `TOKEN|KEY|SECRET` 行，覆盖任意命名的秘密变量）
- 权限：`~/.claude/providers/` 700，`*.env` 600
- 单一布局：新代码一律不读 `~/.claude_env`（`.bak` 备份除外）
- `current` 用相对链接（目标为同目录 basename，如 `qikeyun.env`）
- 绝不自动 push：任务 4 合并后停在本地；任务 5 依赖远程 `git pull`，push 前必须取得用户当次明确许可，拒绝则任务 5 挂起并向 `~/.claude/followups/dotfiles.md` 登记 `[open]` 条目
- 仓库内新增中文文案：全角标点，段末不落句号
- install.sh 保持幂等、可 `DRY_RUN=1` 演练

## Review Focus

1. **token 泄漏**——确认信息／预览／报错里出现 token 值即失败 → 任务 1 泄漏断言（grep 假 token）+ 任务 3 全仓 grep
2. **旧变量残留**——从「设了 `CLAUDE_CODE_MAX_CONTEXT_TOKENS` 的家」切到「没设的家」，该变量必须消失 → 任务 1 stale 断言
3. **fzf 缺失**（远程 ubuntu 大概率没装）——无参数必须退化为纯文本列表而非报错 → 任务 1 无 fzf 测试 + 任务 5 远程验证
4. **名字打错／文件缺失**——`csw gamma` 必须报错、列出可选名、`current` 链接纹丝不动 → 任务 1 unknown-name 测试
5. **远程新 shell 凭证真空**——远程改 zshrc 路径前凭证文件必须已就位 → 任务 5 步骤顺序（先迁文件后改 zshrc）+ `zsh -ic` ENV-OK 验证

---

### Task 1: `zsh/csw.zsh` 函数 + 沙盒测试（假 token，不碰真实凭证）

**Files:**
- Create: `zsh/csw.zsh`

**Interfaces:**
- Consumes: 无（自包含）
- Produces: `csw [provider]` 函数、`_csw` 补全函数；路径一律经 `${CSW_PROVIDERS_DIR:-$HOME/.claude/providers}`（后续任务与测试都依赖这个覆盖变量）；`current` 链接目标为相对 basename

- [ ] **Step 1: 写 `zsh/csw.zsh`，内容如下（zsh 展开与 fzf 调用是咒语级细节，照抄）**

```zsh
# csw — Claude Code 模型供应商切换
#
# 布局：~/.claude/providers/<供应商>.env 一家一文件，current 符号链接指向激活项
# 用法：csw            # 无参数 → fzf 交互选择（无 fzf 则纯文本列表）
#        csw <名字>    # 直接切换
#        csw <TAB>     # 补全供应商名
# 切换只影响当前 shell 与之后新起的进程；运行中的 claude 会话沿用旧值（环境变量进程启动时定格）
# 注意：须在 compinit 执行后 source（zshrc 中 nvm 的 completion 脚本是实际执行者），
#       compdef 未定义时 TAB 补全静默降级，其余用法不受影响
# CSW_PROVIDERS_DIR 仅供沙盒测试覆盖，默认 ~/.claude/providers

csw() {
  local dir="${CSW_PROVIDERS_DIR:-$HOME/.claude/providers}"
  local name cur marker sel
  local -a names
  names=("$dir"/*.env(N:t:r))

  if (( ${#names} == 0 )); then
    print -u2 "csw: $dir 下没有供应商文件（*.env）"
    return 1
  fi

  cur="$(readlink "$dir/current" 2>/dev/null)"

  if (( $# >= 1 )); then
    name="$1"
  elif (( $+commands[fzf] )); then
    # 命令替换捕获（zsh 管道各段都在子 shell 跑，`| read` 拿不到值，不可用）
    sel="$(
      for name in $names; do
        [[ "$name.env" == "$cur" ]] && marker='✓' || marker='-'
        printf '%s %s\n' "$marker" "$name"
      done | fzf --height 40% --reverse \
            --header '选择供应商（Enter 切换，Esc 取消）' \
            --preview "grep -Ev 'TOKEN|KEY|SECRET' '$dir'/{2}.env"
    )"
    # Esc 取消 → fzf 退出码 130、stdout 为空：静默退出，链接不动
    [[ -z "$sel" ]] && return 0
    name="${sel##* }"
  else
    print '可用供应商（用法：csw <名字>）：'
    for name in $names; do
      [[ "$name.env" == "$cur" ]] && marker='✓' || marker='-'
      print "  $marker $name"
    done
    return 0
  fi

  if [[ ! -f "$dir/$name.env" ]]; then
    # (j) 旗标语法是 (j:sep:) 两冒号闭合，漏尾冒号会 error in flags 并中止非交互 shell；
    # 分隔符用 ASCII，多字节字符进旗标在 C locale 下行为未验证，不冒险
    print -u2 "csw: 供应商 '$name' 不存在，可选：${(j:, :)names}"
    return 1
  fi

  ln -sfn "$name.env" "$dir/current" || return 1

  # 清掉旧供应商全部 ANTHROPIC_*（含新文件未声明的残留）与新文件可能不带的上下文变量
  local -a stale
  stale=(${(k)parameters[(I)ANTHROPIC_*]} CLAUDE_CODE_MAX_CONTEXT_TOKENS)
  (( ${#stale} )) && unset -- $stale 2>/dev/null
  source "$dir/current" || return 1

  # 确认信息：供应商 + 显示模型名 + 端点域名，绝不打印 token
  local domain="${ANTHROPIC_BASE_URL#*://}"
  domain="${domain%%/*}"
  print "✓ 已切换到 $name　模型：${ANTHROPIC_DEFAULT_FABLE_MODEL_NAME:-${ANTHROPIC_MODEL:-未知}}　端点：${domain:-未知}"
}

_csw() {
  local dir="${CSW_PROVIDERS_DIR:-$HOME/.claude/providers}"
  local -a names
  names=("$dir"/*.env(N:t:r))
  compadd -a names
}
(( $+functions[compdef] )) && compdef _csw csw
```

实现提示：fzf 的交互 UI 走 tty、选中行走 stdout，因此 `$( )` 捕获不影响交互； Esc 取消时 stdout 为空即视为放弃

- [ ] **Step 2: 语法检查**

Run: `zsh -n zsh/csw.zsh && echo SYNTAX-OK`
Expected: 输出 `SYNTAX-OK`

- [ ] **Step 3: 搭沙盒（临时目录 + 假 token）**

```bash
tmp="$(mktemp -d)"; chmod 700 "$tmp"; out="$(mktemp)"
printf 'export ANTHROPIC_AUTH_TOKEN=fake-a-token\nexport ANTHROPIC_MODEL=model-a\nexport CLAUDE_CODE_MAX_CONTEXT_TOKENS=1000\n' > "$tmp/alpha.env"
printf 'export ANTHROPIC_AUTH_TOKEN=fake-b-token\nexport ANTHROPIC_MODEL=model-b\n' > "$tmp/beta.env"
chmod 600 "$tmp"/*.env
```

- [ ] **Step 4: 跑主测试（切换／残留清理／未知名字／泄漏四类断言）**

```bash
zsh -f -c '
  dir="$1"; out="$3"; source "$2"; export CSW_PROVIDERS_DIR="$dir"
  csw alpha >"$out" 2>&1 || { echo FAIL-switch-alpha; exit 1 }
  [[ "$(readlink "$dir/current")" == alpha.env ]]     || { echo FAIL-link; exit 1 }
  [[ "$ANTHROPIC_MODEL" == model-a ]]                 || { echo FAIL-vars; exit 1 }
  [[ "$CLAUDE_CODE_MAX_CONTEXT_TOKENS" == 1000 ]]     || { echo FAIL-ctx; exit 1 }
  grep -q fake-a-token "$out"                         && { echo FAIL-leak-confirm; exit 1 }
  grep -q model-a "$out"                              || { echo FAIL-confirm-content; exit 1 }
  csw beta >"$out" 2>&1 || { echo FAIL-switch-beta; exit 1 }
  [[ -z "$CLAUDE_CODE_MAX_CONTEXT_TOKENS" ]]          || { echo FAIL-stale-ctx; exit 1 }
  [[ "$ANTHROPIC_MODEL" == model-b ]]                 || { echo FAIL-stale-model; exit 1 }
  grep -qE "fake-(a|b)-token" "$out"                  && { echo FAIL-leak-confirm2; exit 1 }
  csw gamma 2>"$out" && { echo FAIL-unknown-rc; exit 1 }
  [[ "$(readlink "$dir/current")" == beta.env ]]      || { echo FAIL-unknown-link-changed; exit 1 }
  grep -q alpha "$out" && grep -q beta "$out"         || { echo FAIL-unknown-list; exit 1 }
  echo ALL-PASS
' _ "$tmp" "$PWD/zsh/csw.zsh" "$out"
```

Expected: 末行 `ALL-PASS`（沙盒里 current 停在 beta.env，供 Step 5 复用）

- [ ] **Step 5: 无 fzf 退化测试（模拟远程环境）**

```bash
env PATH=/usr/bin:/bin zsh -f -c '
  dir="$1"; out="$3"; source "$2"; export CSW_PROVIDERS_DIR="$dir"
  csw >"$out" 2>&1 || { echo FAIL-nofzf-rc; exit 1 }
  grep -q "✓ beta" "$out" || { echo FAIL-nofzf-mark; exit 1 }
  grep -q alpha "$out"    || { echo FAIL-nofzf-list; exit 1 }
  [[ "$(readlink "$dir/current")" == beta.env ]] || { echo FAIL-nofzf-link; exit 1 }
  echo NOFZF-PASS
' _ "$tmp" "$PWD/zsh/csw.zsh" "$out"
rm -rf "$tmp" "$out"
```

Expected: `NOFZF-PASS`（PATH 去掉 /opt/homebrew/bin 后 `$+commands[fzf]` 为 0）

- [ ] **Step 6: Commit**

```bash
git add zsh/csw.zsh
git commit -m "feat(zsh): csw 供应商切换函数——fzf 交互/直传/TAB 补全三用法，切换即 unset 旧 ANTHROPIC_* 并 source 新配置，确认信息与预览过滤 token"
```

### Task 2: zshrc 接入 + 本机真实凭证迁移（旧文件暂留原位）

**Files:**
- Modify: `zsh/.zshrc:81-84`（凭证 source 段）、`zsh/.zshrc` nvm 块之后（约 232 行后，`csw.zsh` 的 source 行）
- Modify: 仓库外 `~/.claude/providers/`（新建）、`~/.claude_env.bak.20261202`（备份副本）

**Interfaces:**
- Consumes: Task 1 的 `zsh/csw.zsh`（经 `~/.dotfiles/zsh/csw.zsh` 路径 source）
- Produces: `~/.claude/providers/{aliyun,huges,qikeyun}.env` + `current → qikeyun.env`，Task 4/5 的验证依赖此布局

- [ ] **Step 1: 改 `zsh/.zshrc` 第 81-84 行为：**

```zsh
# claude 的模型环境变量与凭证（ANTHROPIC_AUTH_TOKEN 等）。
# ⚠️ 凭证本体在仓库外：~/.claude/providers/<供应商>.env（chmod 600），
# current 符号链接指向激活项；仓库是公开的，token 绝不进库；
# 布局与 csw 切换命令见 dotfiles README「模型供应商凭证」一节
[ -f ~/.claude/providers/current ] && source ~/.claude/providers/current
```

- [ ] **Step 2: 在 nvm 块（`# This loads nvm bash_completion` 行）之后追加：**

```zsh

# csw：claude 模型供应商切换（必须晚于 nvm 的 completion 脚本 source——
# 它是本 zshrc 里 compinit 的实际执行者，compdef 就位后 TAB 补全才能注册）
[ -f ~/.dotfiles/zsh/csw.zsh ] && source ~/.dotfiles/zsh/csw.zsh
```

- [ ] **Step 3: 语法检查**

Run: `zsh -n zsh/.zshrc && echo SYNTAX-OK`
Expected: `SYNTAX-OK`

- [ ] **Step 4: 拆分真实凭证（awk 只写文件不打印内容；旧文件 cp 备份、原文件暂留——合并前旧 zshrc 还在 source 它）**

```bash
mkdir -p ~/.claude/providers && chmod 700 ~/.claude/providers
awk -v dir="$HOME/.claude/providers" '
  /^# *Aliyun/  { f="aliyun.env";  next }
  /^# *Huges/   { f="huges.env";   next }
  /^# *qikeyun/ { f="qikeyun.env"; next }
  f {
    line=$0
    sub(/^# */, "", line)
    if (line ~ /^export /) print line > (dir "/" f)
  }
' ~/.claude_env
chmod 600 ~/.claude/providers/*.env
ln -sfn qikeyun.env ~/.claude/providers/current
cp ~/.claude_env ~/.claude_env.bak.20261202 && chmod 600 ~/.claude_env.bak.20261202
```

- [ ] **Step 5: 验证迁移产物（只数行数，不打印值）**

Run: `ls -l ~/.claude/providers/ && for x in ~/.claude/providers/*.env; do printf '%s: %s exports\n' "${x:t}" "$(grep -c '^export' "$x")"; done`
Expected: `current → qikeyun.env`；三个 .env 各 12 行 export（对照 `~/.claude_env.bak.20261202` 里每块的变量数，如实际块大小不同以原文件为准）；权限 dir=700、文件=600

- [ ] **Step 6: 用真实文件功能验证（子 shell 里来回切，安全）**

```bash
zsh -f -c 'source "$1"; csw huges && readlink ~/.claude/providers/current && csw qikeyun && readlink ~/.claude/providers/current' _ "$PWD/zsh/csw.zsh"
```

Expected: 两次确认信息（含供应商名、模型显示名、端点域名，肉眼确认**无 token**），readlink 依次输出 `huges.env`、`qikeyun.env`

- [ ] **Step 7: Commit**

```bash
git add zsh/.zshrc
git commit -m "feat(zsh): zshrc 凭证 source 改 ~/.claude/providers/current，nvm 块后接入 csw.zsh（compdef 注册依赖 compinit 已执行）"
```

### Task 3: install.sh / README / remote-server.md 联动

**Files:**
- Modify: `install.sh:98-101`（存在性检查）、`install.sh:114-119`（远程指引行）
- Modify: `README.md:20`（凭证不进库表述）、`README.md:58`（远程提示句）、`README.md:60-73`（「创建 ~/.claude_env」整节改写）
- Modify: `docs/remote-server.md:24-44`（凭证迁移段改写为新布局）

**Interfaces:**
- Consumes: Task 2 落定的布局与路径（`~/.claude/providers/current`、`~/.dotfiles/zsh/csw.zsh`）
- Produces: 文档口径，Task 5 远程操作以此为准

- [ ] **Step 1: install.sh 存在性检查（98-101 行）改为：**

```sh
if [ ! -e "$HOME/.claude/providers/current" ]; then
  echo "⚠️  缺少 ~/.claude/providers/current（claude 的 token/端点/模型映射，不进仓库）。"
  echo "    请创建 ~/.claude/providers/<供应商>.env（chmod 600）并 ln -sfn 为 current，"
  echo "    格式见 README「模型供应商凭证」一节；切换用 csw 命令。"
fi
```

- [ ] **Step 2: install.sh 远程指引（114-119 行 echo 块）中 `~/.claude_env` 行改为新路径，并追加一行 csw.zsh 的 source：**

```sh
  echo '    [ -f ~/.claude/providers/current ] && source ~/.claude/providers/current'
```
（该 echo 块末尾追加）
```sh
  echo '    [ -f ~/.dotfiles/zsh/csw.zsh ] && source ~/.dotfiles/zsh/csw.zsh'
```

- [ ] **Step 3: README 第 60-73 行整节改写为「### 2. 模型供应商凭证（~/.claude/providers/，必需，不在仓库内）」，要点：** 仓库公开 token 绝不进库的声明保留；布局图（providers/ 700、各家 .env 600、current 相对链接）；从零创建命令（mkdir/chmod/写一家 .env/ln -sfn）；csw 三种用法各一行示例；生效范围说明（csw 切换对当前 shell 立即生效，运行中的 claude 会话沿用旧值需重启）；第 20 行「凭证不进库」表述与第 58 行远程提示句同步改路径与节名引用

- [ ] **Step 4: docs/remote-server.md 第 24-44 行改写：** 旧 settings.json env 块的迁移目标改为 `~/.claude/providers/<供应商>.env` + `current` 链接；「追加进 ~/.zshrc 的行」示例同步为 Task 3 Step 2 的两行；保留「全新机器直接按 README 创建」的指向

- [ ] **Step 5: 验证**

```bash
grep -rn 'claude_env' --exclude-dir=.git . | grep -vE 'docs/superpowers|claude_env\.bak'
bash -n install.sh && echo SH-OK
DRY_RUN=1 ./install.sh >/dev/null 2>&1 && echo DRYRUN-OK
```

Expected: 第一条 grep **无输出**（仓库正文不再有旧路径；specs/plans 历史文档与 .bak 字样除外）；`SH-OK`；`DRYRUN-OK`

- [ ] **Step 6: Commit**

```bash
git add install.sh README.md docs/remote-server.md
git commit -m "docs+install: 凭证路径全仓切换到 ~/.claude/providers/current——install.sh 检查与远程指引、README 凭证一节改写为 providers 布局与 csw 用法、remote-server.md 同步"
```

### Task 4: 合入 main + 本机真实验证 + 旧文件收尾（不 push）

**Files:**
- Modify: 仓库外 `~/.claude_env` → `~/.claude_env.bak.20261202`（mv 覆盖 Task 2 的 cp 副本，只留一份备份）

**Interfaces:**
- Consumes: Task 1-3 的全部分支提交
- Produces: main 上的完整功能；Task 5 依赖 main 被 push 到 origin（用户许可后）

- [ ] **Step 1: 主仓库拉远程并合并（在 `/Users/jing/Code/GitHub/dotfiles` 执行，用 `git -C` 不 cd）**

```bash
git -C /Users/jing/Code/GitHub/dotfiles pull origin main
git -C /Users/jing/Code/GitHub/dotfiles merge worktree-csw-provider-switch
```

Expected: 合并干净（本分支只动 zsh/、install.sh、README、docs/，与他会话冲突概率低）；有冲突当场解决并 `zsh -n` 复验

- [ ] **Step 2: 真实交互 shell 验证（合并后 `~/.zshrc`、`~/.dotfiles` 符号链接即指向新代码）**

```bash
zsh -ic '[ -n "$ANTHROPIC_AUTH_TOKEN" ] && echo ENV-OK; whence -w csw'
zsh -ic 'csw huges'  && readlink ~/.claude/providers/current
zsh -ic 'csw qikeyun' && readlink ~/.claude/providers/current
```

Expected: `ENV-OK`；`csw is a shell function`（或等价输出）；两次确认信息无 token；readlink 依次 `huges.env`、`qikeyun.env`

- [ ] **Step 3: 手工验证交互项（真终端里各来一次）**

`csw` 无参数 → fzf 弹出、当前项标 ✓、预览窗格只有 BASE_URL/MODEL 类行**无 TOKEN 行**、Esc 取消后 `readlink ~/.claude/providers/current` 不变；`csw <TAB>` → 补全列出三家

- [ ] **Step 4: 旧文件收尾**

```bash
mv -f ~/.claude_env ~/.claude_env.bak.20261202
```

Expected: `~/.claude_env` 不复存在，仅剩 `.bak` 备份（删除时机由用户定）

- [ ] **Step 5: ExitWorktree（remove）离开工作树**

- [ ] **Step 6: 询问用户是否许可 `git push origin main`**

许可 → push 后进入 Task 5；拒绝 → Task 5 挂起，向 `~/.claude/followups/dotfiles.md` 追加 `[open]` 条目（远程迁移待 push），本计划结束

### Task 5: 远程 ubuntu 迁移（依赖 Task 4 的 push 许可）

**Files:**
- Modify: 远程 `~/.claude/providers/`（新建）、远程 `~/.zshrc`（两行）、远程 dotfiles 仓库（git pull）

**Interfaces:**
- Consumes: origin/main 上的 `zsh/csw.zsh` 与新文档口径（Task 3 Step 4）
- Produces: 远程与本机同布局，两机心智模型一致

- [ ] **Step 1: 连通与形状确认（token 一律脱敏显示）**

```bash
ssh ubuntu 'echo REMOTE-OK; readlink -f ~/.dotfiles; grep -nE "^#|^export" ~/.claude_env | sed -E "s/=.*/=<hidden>/"; grep -n claude_env ~/.zshrc'
```

Expected: `REMOTE-OK`；拿到远程仓库真实路径、`~/.claude_env` 的块结构（几家、块头注释原文）、zshrc 中旧行的行号与原文。ssh 别名 `ubuntu` 不通用 `ssh 100.84.64.88`，再不通问用户

- [ ] **Step 2: 远程迁移凭证（先迁文件后改 zshrc，杜绝真空窗口）**

单块（远程常见）：
```bash
ssh ubuntu 'set -e; mkdir -p ~/.claude/providers && chmod 700 ~/.claude/providers
  cp ~/.claude_env ~/.claude/providers/<名字>.env && chmod 600 ~/.claude/providers/<名字>.env
  ln -sfn <名字>.env ~/.claude/providers/current
  cp ~/.claude_env ~/.claude_env.bak.20261202 && chmod 600 ~/.claude_env.bak.20261202'
```
多块：把 Task 2 Step 4 的 awk 状态机原样带过去（块头 pattern 按 Step 1 看到的原文改）。`<名字>` 按 Step 1 的块头判定（如 qikeyun），拿不准问用户

- [ ] **Step 3: 远程 zshrc 改行（sed 备份式修改 + 追加 csw 行；替换串中 `&&` 写作 `\&\&`）**

```bash
ssh ubuntu 'sed -i.pre-csw.bak "s|\[ -f ~/.claude_env \] && source ~/.claude_env|[ -f ~/.claude/providers/current ] \&\& source ~/.claude/providers/current|" ~/.zshrc
grep -qF "source ~/.claude/providers/current" ~/.zshrc || { echo SED-MISS; exit 1 }
echo "[ -f ~/.dotfiles/zsh/csw.zsh ] && source ~/.dotfiles/zsh/csw.zsh" >> ~/.zshrc'
```

Expected: 无 `SED-MISS`；sed 原文与 Step 1 抓到的行不一致时，按实际行内容调整 pattern 再执行

- [ ] **Step 4: 远程拉取新代码并验证**

```bash
ssh ubuntu 'cd "$(readlink -f ~/.dotfiles)" && git pull origin main'
ssh ubuntu 'zsh -ic "[ -n \"\$ANTHROPIC_AUTH_TOKEN\" ] && echo ENV-OK; whence -w csw && csw"'
```

Expected: pull 干净；`ENV-OK`；csw 函数已定义；裸 `csw` 输出供应商列表（远程无 fzf 即纯文本模式，当前项 ✓）

- [ ] **Step 5: 远程旧文件收尾**

```bash
ssh ubuntu 'mv -f ~/.claude_env ~/.claude_env.bak.20261202'
```

- [ ] **Step 6: 汇报并请用户在远程起一个 claude 会话冒烟确认（不代跑，避免消耗用户 token 与远程环境副作用）**
