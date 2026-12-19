#!/usr/bin/env bash
# Script: net-tune.sh
# Project: jiaoben
#
# 一键管理 BBR 与 IPv6（交互式）
#
# 配置文件：
#   /etc/sysctl.d/99-net-tune-bbr.conf
#   /etc/sysctl.d/99-net-tune-ipv6.conf
#
# 用法：
#   sudo jb
#   jb --status

set -euo pipefail
IFS=$'\n\t'

SYSCTL_DIR="${NET_TUNE_SYSCTL_DIR:-/etc/sysctl.d}"
PROC_SYS="${NET_TUNE_PROC_SYS:-/proc/sys}"
BBR_CONF="${SYSCTL_DIR}/99-net-tune-bbr.conf"
IPV6_CONF="${SYSCTL_DIR}/99-net-tune-ipv6.conf"
INPUT_FD=0

RED=""
GREEN=""
YELLOW=""
CYAN=""
BOLD=""
DIM=""
NC=""

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'
    YELLOW=$'\033[1;33m'
    CYAN=$'\033[0;36m'
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    NC=$'\033[0m'
fi

info() {
    printf '%s[信息]%s %s\n' "$CYAN" "$NC" "$*"
}

ok() {
    printf '%s[完成]%s %s\n' "$GREEN" "$NC" "$*"
}

warn() {
    printf '%s[警告]%s %s\n' "$YELLOW" "$NC" "$*" >&2
}

err() {
    printf '%s[错误]%s %s\n' "$RED" "$NC" "$*" >&2
}

show_help() {
    cat <<'EOF'
一键管理 BBR 与 IPv6

用法：
  sudo jb                        启动交互式菜单
  jb --status                    仅检测当前状态（无需 root）
  jb --help                      显示本帮助

功能：
  1. 检测 BBR：未开启时可一键开启，已开启时可一键关闭
  2. 检测 IPv6：已启用时可一键关闭，已关闭时可一键开启

说明：
  - 所有修改都会同步写入 /etc/sysctl.d/ 下由本脚本管理的独立配置文件，重启后仍生效。
  - 开启 BBR 需要内核支持（通常为 Linux 4.9 及以上）。
  - 关闭 BBR 会切换到 cubic；若内核没有 cubic，则切换到 reno。
  - 关闭 IPv6 可能导致依赖 IPv6 的服务中断，通过 IPv6 建立的远程连接会断开。
EOF
}

require_root() {
    if [[ ${EUID} -ne 0 ]]; then
        err "需要 root 权限，请使用：sudo bash $0"
        exit 1
    fi

    if ! command -v sysctl >/dev/null 2>&1; then
        err "未找到 sysctl 命令，无法修改内核网络参数。"
        exit 1
    fi
}

read_sysctl() {
    local name="$1"
    local path="${PROC_SYS}/${name//.//}"
    local value

    [[ -r "$path" ]] || return 1
    value=$(<"$path") || return 1
    value=${value//$'\r'/}
    value=${value//$'\n'/}
    printf '%s\n' "$value"
}

current_cc() {
    read_sysctl "net.ipv4.tcp_congestion_control"
}

cc_available() {
    local name="$1"
    local available

    available=$(read_sysctl "net.ipv4.tcp_available_congestion_control" 2>/dev/null || true)
    [[ " ${available} " == *" ${name} "* ]]
}

bbr_is_enabled() {
    [[ "$(read_sysctl "net.ipv4.tcp_congestion_control" 2>/dev/null || true)" == "bbr" ]]
}

ensure_bbr_supported() {
    cc_available bbr && return 0

    if command -v modprobe >/dev/null 2>&1; then
        modprobe tcp_bbr >/dev/null 2>&1 || true
    fi

    cc_available bbr
}

ipv6_stack_available() {
    [[ -r "${PROC_SYS}/net/ipv6/conf/all/disable_ipv6" ]]
}

ipv6_is_enabled() {
    local all_disabled
    local default_disabled

    ipv6_stack_available || return 1
    all_disabled=$(read_sysctl "net.ipv6.conf.all.disable_ipv6" 2>/dev/null || true)
    default_disabled=$(read_sysctl "net.ipv6.conf.default.disable_ipv6" 2>/dev/null || true)
    [[ "$all_disabled" == "0" && "$default_disabled" == "0" ]]
}

ensure_ipv6_stack() {
    ipv6_stack_available && return 0

    if command -v modprobe >/dev/null 2>&1; then
        modprobe ipv6 >/dev/null 2>&1 || true
    fi

    ipv6_stack_available
}

# 先在目标目录生成临时配置文件，成功应用后再原子替换正式文件。
stage_config() {
    local target="$1"
    local content="$2"
    local dir
    local tmp

    dir=$(dirname -- "$target")
    if ! mkdir -p -- "$dir"; then
        err "无法创建配置目录：$dir"
        return 1
    fi

    if ! tmp=$(mktemp "${target}.tmp.XXXXXX"); then
        err "无法创建临时配置文件：${target}.tmp.XXXXXX"
        return 1
    fi

    if ! printf '%s\n' "$content" >"$tmp"; then
        rm -f -- "$tmp"
        err "无法写入临时配置文件：$tmp"
        return 1
    fi

    if ! chmod 0644 -- "$tmp"; then
        rm -f -- "$tmp"
        err "无法设置配置文件权限：$tmp"
        return 1
    fi

    printf '%s\n' "$tmp"
}

apply_bbr() {
    local target="$1"
    local previous_cc
    local tmp
    local content
    local current

    if ! previous_cc=$(current_cc); then
        err "无法读取当前 TCP 拥塞控制算法。"
        return 1
    fi

    content="# Managed by net-tune.sh - BBR switch"
    content+=$'\n'"net.ipv4.tcp_congestion_control = ${target}"

    if ! tmp=$(stage_config "$BBR_CONF" "$content"); then
        return 1
    fi

    if ! sysctl -p "$tmp" >/dev/null; then
        rm -f -- "$tmp"
        sysctl -w "net.ipv4.tcp_congestion_control=${previous_cc}" >/dev/null 2>&1 || true
        err "应用 BBR 配置失败，已保持原拥塞控制算法。"
        return 1
    fi

    current=$(current_cc 2>/dev/null || true)
    if [[ "$current" != "$target" ]]; then
        rm -f -- "$tmp"
        sysctl -w "net.ipv4.tcp_congestion_control=${previous_cc}" >/dev/null 2>&1 || true
        err "BBR 配置未生效：期望 ${target}，实际为 ${current:-未知}。"
        return 1
    fi

    if ! mv -f -- "$tmp" "$BBR_CONF"; then
        rm -f -- "$tmp"
        sysctl -w "net.ipv4.tcp_congestion_control=${previous_cc}" >/dev/null 2>&1 || true
        err "配置已临时生效，但保存到 ${BBR_CONF} 失败，已回滚。"
        return 1
    fi

    if [[ "$target" == "bbr" ]]; then
        ok "BBR 已开启并持久化。新建立的 TCP 连接将使用 BBR。"
    else
        ok "BBR 已关闭并持久化，当前 TCP 拥塞控制算法：${target}。"
    fi
}

enable_bbr() {
    if bbr_is_enabled; then
        info "BBR 已经开启，无需重复操作。"
        return 0
    fi

    if ! ensure_bbr_supported; then
        err "当前内核未提供 BBR（需要 Linux 4.9+，或先加载 tcp_bbr 模块）。"
        return 1
    fi

    apply_bbr "bbr"
}

disable_bbr() {
    local target=""

    if ! bbr_is_enabled; then
        info "BBR 尚未开启，无需关闭。"
        return 0
    fi

    if cc_available "cubic"; then
        target="cubic"
    elif cc_available "reno"; then
        target="reno"
    else
        err "内核既未提供 cubic 也未提供 reno，无法安全关闭 BBR。"
        return 1
    fi

    apply_bbr "$target"
}

apply_ipv6_to_interfaces() {
    local target="$1"
    local failed=0
    local file

    for file in "${PROC_SYS}/net/ipv6/conf"/*/disable_ipv6; do
        [[ -f "$file" ]] || continue
        if ! printf '%s\n' "$target" >"$file" 2>/dev/null; then
            err "无法设置接口 IPv6 参数：$file"
            failed=1
        fi
    done

    return "$failed"
}

ipv6_interfaces_match() {
    local target="$1"
    local file
    local value

    for file in "${PROC_SYS}/net/ipv6/conf"/*/disable_ipv6; do
        [[ -f "$file" ]] || continue
        value=$(<"$file") || return 1
        value=${value//$'\r'/}
        value=${value//$'\n'/}
        [[ "$value" == "$target" ]] || return 1
    done

    return 0
}

apply_ipv6() {
    local target="$1"
    local tmp
    local content

    if [[ "$target" == "0" ]]; then
        content="# Managed by net-tune.sh - IPv6 enabled"
    else
        content="# Managed by net-tune.sh - IPv6 disabled"
    fi
    content+=$'\n'"net.ipv6.conf.all.disable_ipv6 = ${target}"
    content+=$'\n'"net.ipv6.conf.default.disable_ipv6 = ${target}"
    content+=$'\n'"net.ipv6.conf.lo.disable_ipv6 = ${target}"

    if ! tmp=$(stage_config "$IPV6_CONF" "$content"); then
        return 1
    fi

    if ! sysctl -p "$tmp" >/dev/null; then
        rm -f -- "$tmp"
        err "应用 IPv6 配置失败。"
        return 1
    fi

    if ! apply_ipv6_to_interfaces "$target"; then
        rm -f -- "$tmp"
        err "部分网络接口的 IPv6 状态设置失败，配置未写入持久化文件。"
        return 1
    fi

    if ! ipv6_interfaces_match "$target"; then
        rm -f -- "$tmp"
        err "IPv6 状态校验失败，配置未写入持久化文件。"
        return 1
    fi

    if ! mv -f -- "$tmp" "$IPV6_CONF"; then
        rm -f -- "$tmp"
        err "IPv6 配置已临时生效，但保存到 ${IPV6_CONF} 失败。"
        return 1
    fi

    if [[ "$target" == "0" ]]; then
        ok "IPv6 已开启并持久化。"
    else
        ok "IPv6 已关闭并持久化。"
    fi
}

enable_ipv6() {
    if ipv6_is_enabled; then
        info "IPv6 已经启用，无需重复操作。"
        return 0
    fi

    if ! ensure_ipv6_stack; then
        local cmdline=""
        if [[ -r /proc/cmdline ]]; then
            cmdline=$(< /proc/cmdline)
        fi

        if [[ " ${cmdline} " == *" ipv6.disable=1 "* ]]; then
            err "当前内核未加载 IPv6（启动参数包含 ipv6.disable=1）。请先移除该启动参数并重启后再试。"
        else
            err "当前内核未提供 IPv6 栈，无法开启。"
        fi
        return 1
    fi

    apply_ipv6 "0"
}

disable_ipv6() {
    if ! ipv6_stack_available; then
        info "当前内核未加载 IPv6，已是关闭状态。"
        return 0
    fi

    if ! ipv6_is_enabled; then
        info "IPv6 已经关闭，无需重复操作。"
        return 0
    fi

    apply_ipv6 "1"
}

show_status() {
    local cc=""

    printf '\n%s==================== 网络状态 ====================%s\n' "$BOLD" "$NC"

    if bbr_is_enabled; then
        printf '  BBR 加速 : %s已开启%s (bbr)\n' "$GREEN" "$NC"
    elif cc_available "bbr"; then
        cc=$(current_cc 2>/dev/null || true)
        [[ -n "$cc" ]] || cc="未知"
        printf '  BBR 加速 : %s未开启%s (当前: %s)\n' "$YELLOW" "$NC" "$cc"
    else
        printf '  BBR 加速 : %s不可用%s (内核未提供 bbr)\n' "$RED" "$NC"
    fi

    if ! ipv6_stack_available; then
        printf '  IPv6     : %s不可用%s (内核未加载 IPv6 栈)\n' "$RED" "$NC"
    elif ipv6_is_enabled; then
        printf '  IPv6     : %s已启用%s\n' "$GREEN" "$NC"
    else
        printf '  IPv6     : %s已关闭%s\n' "$YELLOW" "$NC"
    fi

    printf '%s==================================================%s\n' "$BOLD" "$NC"
}

confirm() {
    local prompt="$1"
    local reply=""

    printf '%s [y/N]: ' "$prompt"
    if IFS= read -r -u "$INPUT_FD" reply; then
        case "$reply" in
            y|Y|yes|YES|Yes)
                return 0
                ;;
        esac
    else
        printf '\n'
    fi

    return 1
}

pause_screen() {
    local ignored_input=""

    printf '\n%s按 Enter 返回主菜单...%s' "$DIM" "$NC"
    if ! IFS= read -r -u "$INPUT_FD" ignored_input; then
        printf '\n'
    fi
    : "$ignored_input"
}

interactive_menu() {
    local choice=""

    while true; do
        printf '\n\n%s================= 一键网络管理工具 =================%s\n' "$BOLD" "$NC"
        show_status
        printf '\n%s可选操作：%s\n' "$BOLD" "$NC"

        if bbr_is_enabled; then
            printf '  %s1)%s 一键关闭 BBR\n' "$CYAN" "$NC"
        elif cc_available "bbr"; then
            printf '  %s1)%s 一键开启 BBR\n' "$CYAN" "$NC"
        else
            printf '  %s1)%s 尝试开启 BBR\n' "$CYAN" "$NC"
        fi

        if ipv6_is_enabled; then
            printf '  %s2)%s 一键关闭 IPv6\n' "$CYAN" "$NC"
        else
            printf '  %s2)%s 一键开启 IPv6\n' "$CYAN" "$NC"
        fi

        printf '  %sr)%s 刷新状态\n' "$CYAN" "$NC"
        printf '  %s0)%s 退出\n\n' "$CYAN" "$NC"
        printf '请选择 [0-2/r]: '

        if ! IFS= read -r -u "$INPUT_FD" choice; then
            printf '\n'
            break
        fi

        case "$choice" in
            1)
                if bbr_is_enabled; then
                    if confirm "确认关闭 BBR 并切换为其他拥塞控制算法？"; then
                        disable_bbr || true
                    else
                        info "已取消。"
                    fi
                else
                    if confirm "确认开启 BBR 加速？"; then
                        enable_bbr || true
                    else
                        info "已取消。"
                    fi
                fi
                pause_screen
                ;;
            2)
                if ipv6_is_enabled; then
                    warn "关闭 IPv6 可能导致依赖 IPv6 的服务中断；若你正通过 IPv6 连接服务器，当前连接也会断开。"
                    if confirm "确认关闭 IPv6？"; then
                        disable_ipv6 || true
                    else
                        info "已取消。"
                    fi
                else
                    if confirm "确认开启 IPv6？"; then
                        enable_ipv6 || true
                    else
                        info "已取消。"
                    fi
                fi
                pause_screen
                ;;
            r|R)
                ;;
            0|q|Q)
                info "已退出。"
                break
                ;;
            "")
                ;;
            *)
                warn "无效选择：$choice"
                pause_screen
                ;;
        esac
    done
}

prepare_input() {
    # 兼容 "curl ... | sudo bash"：脚本从标准输入读入时，交互输入改从终端读取。
    if [[ ! -t 0 ]]; then
        if exec 3</dev/tty 2>/dev/null; then
            INPUT_FD=3
        fi
    fi
}

main() {
    if (( $# > 1 )); then
        err "参数过多。"
        show_help
        exit 2
    fi

    case "${1:-}" in
        -h|--help)
            show_help
            ;;
        -s|--status)
            show_status
            ;;
        "")
            require_root
            prepare_input
            interactive_menu
            ;;
        *)
            err "未知参数：$1"
            show_help
            exit 2
            ;;
    esac
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
