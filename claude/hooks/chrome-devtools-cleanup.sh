#!/usr/bin/env bash
# =============================================================================
# chrome-devtools-cleanup.sh —— SessionEnd hook：回收 chrome-devtools CLI 守护进程
#
# 背景：chrome-devtools-mcp 的 CLI 模式会把守护进程（daemon）刻意生成为
# detached（脱离父进程），且没有空闲超时——调试结束后 daemon 和它持有的
# 无头 Chrome 会无限期残留。残留的无头 Chrome 与用户正常 Chrome 共用
# /Applications/Google Chrome.app，macOS 会把「打开 Chrome」请求转给无头
# 实例，表现为 Chrome 打不开（2026-12-19 实际踩坑）。
#
# 本 hook 在会话真正结束时停掉 daemon：
#   1. 并行守卫：还有其他 claude 会话存活则跳过（daemon 是全机共享的，
#      不能因为一个会话退出就掐断别的会话正在用的浏览器）
#   2. 优先用官方 CLI `chrome-devtools stop`（若已全局安装）
#   3. 否则走 CLI 自身的 fallback 路径：向 pid 文件里的进程发 SIGTERM，
#      daemon 的信号处理器会自己关浏览器、删 socket/pid 文件（干净退出）
#
# matcher 只匹配 logout|prompt_input_exit|other，不匹配 clear——
# /clear 时会话还活着，不应回收。
#
# 任何情况都 exit 0——hook 非零退出会被 claude 当作阻断/反馈信号。
#
# 用法：由 ~/.claude/settings.json 的 SessionEnd hooks 调用；
#       手动测试/强制回收可加 --force 跳过并行守卫。
# =============================================================================

set -u

force=0
[ "${1:-}" = "--force" ] && force=1

# --- 1. 并行守卫 -------------------------------------------------------------
# SessionEnd 触发时本会话进程可能尚存活（n=1 即只剩自己）也可能已退出（n=0），
# 两种情况都应回收；n>1 说明还有别的会话，跳过。
if [ "$force" -eq 0 ]; then
    n=$(pgrep -x claude 2>/dev/null | wc -l | tr -d '[:space:]')
    if [ "${n:-0}" -gt 1 ]; then
        exit 0
    fi
fi

# --- 2. 优先官方 CLI ---------------------------------------------------------
if command -v chrome-devtools >/dev/null 2>&1; then
    chrome-devtools stop >/dev/null 2>&1
    exit 0
fi

# --- 3. fallback：pid 文件 + SIGTERM -----------------------------------------
# runtime 目录规则（daemon/utils.js getRuntimeHome）：macOS 为
# /tmp/chrome-devtools-mcp-<uid>[-<sessionId>]，pid 文件固定名 daemon.pid。
for pidfile in "/tmp/chrome-devtools-mcp-$(id -u)"*/daemon.pid; do
    [ -f "$pidfile" ] || continue
    pid=$(tr -d '[:space:]' < "$pidfile" 2>/dev/null)
    # 只接受纯数字 pid
    case "$pid" in
        ''|*[!0-9]*) continue ;;
    esac
    # 确认进程确实是 daemon 再杀，避免 pid 复用误杀无辜进程
    if ps -p "$pid" -o command= 2>/dev/null | grep -q 'chrome-devtools-mcp.*daemon\.js'; then
        kill -TERM "$pid" 2>/dev/null
    fi
done

exit 0