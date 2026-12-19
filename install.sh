#!/usr/bin/env bash
#
# Linux Net Tune 一键安装脚本
#
# 用法：
#   sudo bash install.sh
#   sudo bash install.sh --no-run
#
# 默认从 wwpanni/jiaoben 的 main 分支下载并安装为 jb。

set -euo pipefail
IFS=$'\n\t'

REPO="${NET_TUNE_REPO:-wwpanni/jiaoben}"
BRANCH="${NET_TUNE_BRANCH:-main}"
RAW_BASE="${NET_TUNE_RAW_BASE:-https://raw.githubusercontent.com/${REPO}/${BRANCH}}"
SOURCE_URL="${RAW_BASE%/}/net-tune.sh"
INSTALL_PATH="${NET_TUNE_INSTALL_PATH:-/usr/local/bin/jb}"

TMP_DIR=""
TMP_INSTALL=""

RED=""
GREEN=""
CYAN=""
NC=""

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'
    CYAN=$'\033[0;36m'
    NC=$'\033[0m'
fi

info() {
    printf '%s[信息]%s %s\n' "$CYAN" "$NC" "$*"
}

ok() {
    printf '%s[完成]%s %s\n' "$GREEN" "$NC" "$*"
}

err() {
    printf '%s[错误]%s %s\n' "$RED" "$NC" "$*" >&2
}

show_help() {
    cat <<EOF
Linux Net Tune 安装脚本

用法：
  sudo bash install.sh           下载、安装并启动交互式菜单
  sudo bash install.sh --no-run  只安装，不自动启动
  bash install.sh --help        显示本帮助

默认安装位置：
  /usr/local/bin/jb

默认下载来源：
  ${SOURCE_URL}

环境变量：
  NET_TUNE_REPO           GitHub 仓库，默认：${REPO}
  NET_TUNE_BRANCH         分支名称，默认：${BRANCH}
  NET_TUNE_RAW_BASE       完整 Raw 基础地址（优先于 REPO/BRANCH）
  NET_TUNE_INSTALL_PATH   安装路径，默认：/usr/local/bin/jb
EOF
}

require_root() {
    if [[ ${EUID} -ne 0 ]]; then
        err "需要 root 权限，请使用 sudo 运行安装脚本。"
        exit 1
    fi
}

cleanup() {
    if [[ -n "$TMP_INSTALL" && -e "$TMP_INSTALL" ]]; then
        rm -f -- "$TMP_INSTALL" || true
    fi
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
        rm -rf -- "$TMP_DIR" || true
    fi
}

download_file() {
    local url="$1"
    local output="$2"
    local downloaded=0

    if command -v curl >/dev/null 2>&1; then
        if curl -fsSL \
            --connect-timeout 15 \
            --retry 3 \
            --retry-delay 2 \
            --max-time 120 \
            "$url" -o "$output"; then
            downloaded=1
        fi
    fi

    if (( downloaded == 0 )) && command -v wget >/dev/null 2>&1; then
        if wget -q -T 15 -t 3 -O "$output" "$url"; then
            downloaded=1
        fi
    fi

    if (( downloaded == 0 )); then
        err "下载失败：$url"
        err "请检查网络连接、仓库地址和分支名称。"
        return 1
    fi
}

validate_payload() {
    local file="$1"

    if [[ ! -s "$file" ]]; then
        err "下载的脚本为空：$file"
        return 1
    fi

    if ! bash -n "$file"; then
        err "下载内容不是有效的 Bash 脚本。"
        return 1
    fi

    if ! grep -q '^# Script: net-tune\.sh$' "$file"; then
        err "下载内容不是有效的 net-tune.sh（缺少校验标记）。"
        return 1
    fi
}

install_net_tune() {
    local payload=""
    local install_dir=""

    if ! TMP_DIR=$(mktemp -d); then
        err "无法创建临时目录。"
        return 1
    fi

    payload="${TMP_DIR}/net-tune.sh"
    if ! download_file "$SOURCE_URL" "$payload"; then
        return 1
    fi

    if ! validate_payload "$payload"; then
        return 1
    fi

    install_dir=$(dirname -- "$INSTALL_PATH")
    if ! mkdir -p -- "$install_dir"; then
        err "无法创建安装目录：$install_dir"
        return 1
    fi

    TMP_INSTALL="${INSTALL_PATH}.tmp.$$"
    if ! cp -- "$payload" "$TMP_INSTALL"; then
        err "无法复制脚本到临时安装路径：$TMP_INSTALL"
        return 1
    fi

    if ! chmod 0755 -- "$TMP_INSTALL"; then
        err "无法设置执行权限。"
        return 1
    fi

    if ! mv -f -- "$TMP_INSTALL" "$INSTALL_PATH"; then
        err "无法安装到：$INSTALL_PATH"
        return 1
    fi

    TMP_INSTALL=""
    ok "已安装：${INSTALL_PATH}"
}

main() {
    local no_run=0

    while (( $# > 0 )); do
        case "$1" in
            --no-run)
                no_run=1
                shift
                ;;
            -h|--help)
                show_help
                return 0
                ;;
            *)
                err "未知参数：$1"
                show_help
                exit 2
                ;;
        esac
    done

    require_root
    trap cleanup EXIT

    install_net_tune || exit 1

    if (( no_run == 1 )); then
        info "之后可运行：sudo ${INSTALL_PATH}"
        return 0
    fi

    if [[ -t 0 ]] || (: </dev/tty) 2>/dev/null; then
        info "正在启动交互式菜单..."
        cleanup
        trap - EXIT
        exec "$INSTALL_PATH"
    fi

    info "未检测到交互终端，已跳过自动启动。"
    info "之后可运行：sudo ${INSTALL_PATH}"
}

if [[ -z "${BASH_SOURCE[0]:-}" || "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
