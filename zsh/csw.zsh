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
  (( ${#names} )) && compadd -a names
}
(( $+functions[compdef] )) && compdef _csw csw
