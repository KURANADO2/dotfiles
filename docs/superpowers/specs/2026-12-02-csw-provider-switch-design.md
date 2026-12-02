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
2. ccswitch 的卸载清理

**反目标（做成这样即失败）**

1. token 出现在任何终端输出、fzf 预览、确认信息、仓库文件中
2. 远程 ubuntu 在拉取新 zshrc 时凭证文件未就位，claude 因缺 token 起不来——靠迁移顺序杜绝（见约束 3）

## 3. 约束

1. dotfiles 仓库公开：凭证文件绝不进库，仓库内只放布局约定与函数代码
2. 权限：`~/.claude/providers/` 为 700，`*.env` 为 600
3. 单一布局，不留 fallback：zshrc 只 `source ~/.claude/providers/current`（保留 `-f` 守卫，文件缺失时静默跳过而非报错）。远程 ubuntu 的迁移纳入本次范围，靠顺序杜绝断档：本机迁移验证 → ssh 迁移远程凭证文件 → 远程 `git pull` dotfiles 拿到新 zshrc
4. `~/.claude` 目录归 Claude Code 所有、会自己长新目录（`session-env`、`daemon` 等），故用 `providers/` 而非 `env/` 避开未来撞名
5. 函数放仓库独立文件 `zsh/csw.zsh`，不内联 zshrc——远程 ubuntu 的 `~/.zshrc` 是手工追加行（install.sh 最小集不链接仓库 zshrc），内联则远程拿不到函数；独立文件两边各一行 source，更新随 git pull 走。source 位置：zshrc 的 nvm 块（约 232 行）之后——nvm 的 completion 脚本是现状里 compinit 的实际执行者，晚于它 source 才有 `compdef` 可注册补全；`csw.zsh` 内以 `$+functions[compdef]` 守卫，补全系统未就绪时 TAB 补全静默降级，fzf 与直传参数不受影响。凭证 source 行仍留在原 81-84 行位置（改新路径）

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
   - 切换动作：`ln -sfn` 改链接（**相对目标** `qikeyun.env`，目录整体改名/迁移不断链）→ unset 旧变量（通配扫描全部 `ANTHROPIC_*` + 显式 `CLAUDE_CODE_MAX_CONTEXT_TOKENS`，覆盖「新文件没声明的旧变量残留」）→ source 新文件 → 打印确认（供应商名 + 显示模型名 + BASE_URL 域名，无 token）
   - 目录可覆盖：函数内路径一律走 `${CSW_PROVIDERS_DIR:-$HOME/.claude/providers}`，沙盒测试用临时目录 + 假 token 验证，不碰真实凭证
   - fzf 不存在（远程常见）时无参数退化为纯文本列表（当前项标 ✓）+ 用法提示，不报错
   - fzf 中 Esc 取消：静默返回，链接不动
4. 迁移（本机与远程同批，顺序即约束 3）：拆分 `~/.claude_env` 各块为独立文件（当前激活的 qikeyun 块作为 `current` 初始指向；远程通常只有一家，一个 `.env` + `current` 即可）。**旧文件先 `cp` 备份、原文件暂留原位**——zshrc 改动合入 main 前，新开的 shell 还在走旧路径 source `~/.claude_env`，提前 mv 会造成凭证真空窗口；合并验证通过后再把原文件改名 `~/.claude_env.bak.20261202`，确认新机制稳定后由用户自行删除
5. 联动修改：zshrc 第 81-84 行（改 source `providers/current`）+ nvm 块后加 `csw.zsh` 的 source 行、新建 `zsh/csw.zsh`、install.sh 第 98-101/114-119 行（存在性检查改查 `providers/current`，远程指引行同步新路径并补 csw.zsh source 行）、README 第 20/60-73 行「创建 ~/.claude_env」一节改写为 providers 布局与 csw 用法、docs/remote-server.md 第 24-44 行同步改写远程凭证布局

## 6. 留给实施的内容

1. `csw` 函数与补全的具体代码
2. 迁移的操作顺序（本机：先建目录拆文件、验证 source 成功、再改 zshrc、最后备份旧文件；远程：ssh 迁移凭证 → 远程 pull dotfiles → 远程验证）
3. README / install.sh / remote-server.md 的具体文案
4. 验证清单：本机与远程新 shell source 成功、`csw` 三种用法、切换后 `env | grep ANTHROPIC` 变量集正确、install.sh 检查通过、远程 claude 可正常起会话
