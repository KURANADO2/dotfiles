# 设计：csw——Claude Code 模型供应商切换（2026-12-02）

## 1. 意图与背景

用户长期使用中转服务访问 Claude Code（阿里云百炼 → huges → 齐客云），凭证与模型映射外置在 `~/.claude_env`，切换供应商靠「复制块 + 手工注释」：容易漏注释导致新 token 打旧端点、当前激活哪家不可见、改完对已开 shell 无效。ccswitch 用过，嫌不方便，回归手工文件但想要更优雅的形态。

本次改动把凭证拆成「一家一文件」，用符号链接表达激活态，配一个 `csw` zsh 函数完成交互式切换。

## 2. 目标 / 非目标 / 反目标

**目标**

1. 切换原子化：不再有「注释漏一半」的中间态
2. 激活供应商一眼可见：`ls -l ~/.claude/providers/current`
3. 切换立即生效于当前 shell：函数内 unset 旧变量 + source 新文件，无需开新终端（已运行的 claude 进程不受影响，这是环境变量机制，接受）
4. fzf 交互式选择 + 直接传参 + TAB 补全三种用法

**非目标**

1. 方向 B（启动时按会话注入、多 pane 并行不同供应商）——将来可在此布局上叠加
2. 远程 ubuntu 服务器的同步迁移——远程暂留旧布局，zshrc 做双布局兼容（见约束 3），迁移另起单
3. ccswitch 的卸载清理

**反目标（做成这样即失败）**

1. token 出现在任何终端输出、fzf 预览、确认信息、仓库文件中
2. 远程服务器上的 zshrc 因路径变更而 source 失败

## 3. 约束

1. dotfiles 仓库公开：凭证文件绝不进库，仓库内只放布局约定与函数代码
2. 权限：`~/.claude/providers/` 为 700，`*.env` 为 600
3. zshrc 双布局兼容（远程未迁移前不能断）：
   ```sh
   if   [ -f ~/.claude/providers/current ]; then source ~/.claude/providers/current
   elif [ -f ~/.claude_env ];               then source ~/.claude_env
   fi
   ```
4. `~/.claude` 目录归 Claude Code 所有、会自己长新目录（`session-env`、`daemon` 等），故用 `providers/` 而非 `env/` 避开未来撞名
5. 函数与 zshrc 现有风格一致：内联定义（同 `y()`、`tnew()`），放第 82 行 source 段附近

## 4. 候选方案与取舍（已与用户讨论）

| 方案 | 形态 | 取舍 | 结论 |
|------|------|------|------|
| A | profile 目录 + `current` 符号链接 + `csw` 函数 | 改动最小、状态可见、切换原子；已开 claude 会话不受影响（机制使然） | **用户选定** |
| B | 不改全局，`claude-as <名>` 启动时注入 | 支持多 pane 并行不同供应商；但 clw、彩球守护进程等所有拉起入口都要适配 | 留作后续叠加 |
| C | 每供应商一个 `CLAUDE_CONFIG_DIR` | 官方机制，但会话历史、插件、hooks、followups 全部分裂 | 否决 |

## 5. 已定决策

1. 函数名 `csw`（claude switch；用户原提议 cmp 与 POSIX 工具 `/usr/bin/cmp` 冲突，已否决）
2. 布局（用户确认 providers/current 方案）：
   ```
   ~/.claude/providers/          # chmod 700
   ├── aliyun.env                # 原 dashscope 块
   ├── huges.env
   ├── qikeyun.env
   └── current → qikeyun.env     # csw 只改这条链接
   ```
3. `csw` 行为：
   - 无参数：fzf 列出 `providers/*.env`（basename 去 `.env`），当前激活项标 `✓`；预览只显示 BASE_URL 域名与 `_MODEL_NAME` 显示名，**过滤一切 TOKEN 行**
   - `csw <名>`：校验文件存在后直切，不存在则报错并列出可选名
   - `csw <TAB>`：compadd 补全
   - 切换动作：`ln -sfn` 改链接 → unset 旧变量（固定清单 `ANTHROPIC_AUTH_TOKEN`、`ANTHROPIC_BASE_URL`、`ANTHROPIC_MODEL`、`ANTHROPIC_DEFAULT_{FABLE,OPUS,SONNET,HAIKU}_MODEL{,_NAME}`、`CLAUDE_CODE_MAX_CONTEXT_TOKENS`，另通配扫描其余 `ANTHROPIC_*`）→ source 新文件 → 打印确认（供应商名 + 显示模型名 + BASE_URL 域名，无 token）
4. 迁移：拆分 `~/.claude_env` 三个块为独立文件（当前激活的 qikeyun 块作为 `current` 初始指向），原文件改名 `~/.claude_env.bak.20261202` 保留，确认新机制可用后由用户自行删除
5. 联动修改：zshrc 第 82-84 行（双布局兼容 + `csw` 函数）、install.sh 第 98-100/116 行（存在性检查改查 `providers/current`，保留旧路径 fallback 提示）、README「创建 ~/.claude_env」一节改写为 providers 布局与 csw 用法、docs/remote-server.md 注明远程仍旧布局待迁移

## 6. 留给实施的内容

1. `csw` 函数与补全的具体代码
2. 迁移的操作顺序（先建目录拆文件、验证 source 成功、再改 zshrc、最后备份旧文件）
3. README / install.sh 的具体文案
4. 验证清单：新 shell source 成功、`csw` 三种用法、切换后 `env | grep ANTHROPIC` 变量集正确、install.sh 检查通过
