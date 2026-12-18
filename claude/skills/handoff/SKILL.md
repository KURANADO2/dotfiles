---
name: handoff
description: Use when 需要另起单、任务交接、handoff、开新会话修复某个问题时——生成自包含的四段式交接简报、在待办登记簿登记并标记条目，再用 clw 在当前窗口分出新 pane 直接开工。触发词：另起单、交接、handoff、开新会话修复。
---

# handoff —— 任务接力操作规程

## 1. 生成四段式交接简报

简报必须**自包含**：新会话没有本会话的任何上下文，禁止「如上所述」「刚才那个问题」这类指代，必要信息一律写全。四段固定为：

1. 【背景】现状与问题是怎么发现的——贴真实报错、真实数字、真实路径，不贴抽象描述
2. 【要做什么】明确的动作清单，多项时标优先级
3. 【关键文件】逐个列出要读/要改的文件路径及其作用
4. 【验收标准】可执行的验证命令与判定条件（新会话要能独立自证完成）

简报末尾必须附**销单职责**一段，原文照抄：

> 修复完成并验证通过后，把 ~/.claude/followups/<项目名>.md 中对应条目的状态改为 [done] 销单；条目格式与登记规则见 ~/.dotfiles/claude/CLAUDE.tmux.md「待办登记簿」一节。

## 2. 简报落盘为临时文件

写入 `/tmp/handoff-<任务名>-$(date +%Y%m%d).md`。用文件传递而非命令行参数，规避超长简报的转义风险。

## 3. 登记簿标记 handed-off

登记簿路径 `~/.claude/followups/<项目名>.md`（项目名 = git 主仓库根目录 basename，worktree 归一到主仓库；非 git 目录用 cwd 的 basename）：

- 对应条目已存在 → 把状态标记改为 `[handed-off(任务名)]`
- 尚未登记（本会话现场发现的问题）→ 先按 CLAUDE.tmux.md 的条目模板追加 `[open]` 条目，再改为 `[handed-off(任务名)]`
- 登记簿文件不存在 → 连同文件头一起创建（模板见 CLAUDE.tmux.md）

## 4. 拉起新 pane

在**目标工程目录**（不是 dotfiles）执行：

```bash
clw <任务名> --brief-file /tmp/handoff-<任务名>-<日期>.md
```

一律在当前窗口右侧分出新 pane；**仅当用户在本次对话中明确要求开新窗口时才加 `-w` 开独立窗口**，禁止以「长期任务/需要大画面」为由自行加 `-w`（2026-12-18 用户拍板：默认一律 pane）。任务名用短横线小写风格、动词开头，如 `fix-followups-count`。注意：clw 默认带 `--dangerously-skip-permissions`（无人值守接力），简报的文件边界必须写清。

**工作树内调用时 clw 自动回主仓根拉起新会话**（`-c/--continue` 除外）：生在别人建的树里的会话会被 harness 工作树隔离守卫禁掉一切主仓 git，收尾无法自己合并。因此：

- 简报的【要做什么】第一条应写「开工先 EnterWorktree（baseRef=head）」，让新会话自建工作树（这样收尾才能 ExitWorktree 回主仓自行合并）
- 新会话收尾按用户级 CLAUDE.md「开发完成一律自动合入 main」执行：主仓 `git pull origin main` → merge → 复跑门禁 → ExitWorktree，不 push

## 5. 回报

向用户汇报三件事：新 pane 的任务名、简报文件路径、登记簿条目的状态变化（`[open]` → `[handed-off(任务名)]`）。
