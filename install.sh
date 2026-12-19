#!/usr/bin/env bash
# 将 jb 安装到当前目录，并为它创建全局命令。安装过程不修改网络设置。

is_jb_file() {
    [[ -f $1 && ! -L $1 ]] && grep -Fxq '# wwpanni/jiaoben: jb' "$1"
}

# 全局命令可能以 root 身份运行，不能让其他用户替换它指向的脚本或目录。
check_install_dir() {
    local dir=$PWD owner mode
    while :; do
        read -r owner mode < <(stat -c '%u %a' -- "$dir") || return 1
        # 允许 /tmp 这类带粘滞位的上级目录，但不直接在共享目录内安装。
        if (( owner != 0 && owner != EUID )) ||
           { (( 8#$mode & 0022 )) && [[ $dir == "$PWD" || ! -k $dir ]]; }; then
            echo "目录不安全：$dir。请切换到仅 root 可写的目录后重新安装。" >&2
            return 1
        fi
        [[ $dir != / ]] || break
        dir=${dir%/*}
        dir=${dir:-/}
    done
}

install_jb() (
    set -e
    local url='https://raw.githubusercontent.com/wwpanni/jiaoben/main/jb.sh'
    local bin_dir=/usr/local/bin dest entry previous='' tmp
    [[ $(uname -s) == Linux ]] || { echo '仅支持 Linux。' >&2; exit 1; }
    (( EUID == 0 )) || { echo '安装需要 root 权限，请先执行 sudo -i。' >&2; exit 1; }
    command -v curl >/dev/null || { echo '请先安装 curl。' >&2; exit 1; }

    cd -P .
    check_install_dir
    dest=${PWD%/}/jb
    mkdir -p -- "$bin_dir"
    entry=$bin_dir/jb
    [[ ! . -ef $bin_dir ]] || entry=$dest
    if [[ $dest != "$entry" && ( -L $dest || -e $dest ) ]] && ! is_jb_file "$dest"; then
        echo "已有其他文件占用 $dest，已停止安装。" >&2
        exit 1
    fi
    # 旧版是全局普通文件。链接已指向本次目标时可原地修复，否则须验证旧脚本。
    if [[ -L $entry ]]; then
        previous=$(readlink -- "$entry")
        if [[ $previous != "$dest" || $entry == "$dest" ]] &&
           { [[ $previous != /* || ${previous##*/} != jb ]] || ! is_jb_file "$previous"; }; then
            echo "无法确认 $entry 是本项目的链接，已停止安装。" >&2
            exit 1
        fi
    elif [[ -e $entry ]] && ! is_jb_file "$entry"; then
        echo "已有其他程序占用 $entry，已停止安装。" >&2
        exit 1
    fi

    tmp=$(mktemp "${PWD%/}/.jb.XXXXXX")
    trap 'rm -f -- "${tmp:?}"' EXIT
    trap 'exit 1' HUP INT TERM
    echo '正在下载 jb…'
    curl -fsSL --retry 2 --connect-timeout 10 --max-time 60 "$url" -o "$tmp"
    if ! is_jb_file "$tmp" || ! bash -n "$tmp"; then
        echo '下载的文件不是有效的 jb 脚本，未替换原命令。' >&2
        exit 1
    fi
    chmod 0755 "$tmp"
    mv -fT -- "$tmp" "$dest"
    trap - EXIT
    printf '脚本已安装到：%s\n' "$dest"
    if [[ $entry != "$dest" && $previous != "$dest" ]]; then
        if ! ln -sfnT -- "$dest" "$entry"; then
            echo '全局命令创建失败，仍可在当前目录运行 ./jb。' >&2
            exit 1
        fi
    fi
    if [[ -n $previous && $previous != "$dest" ]]; then
        printf '已切换全局命令，旧脚本保留在：%s\n' "$previous"
    fi
    echo '输入 jb 打开菜单，输入 jb --status 查看状态。'
    if [[ -t 0 ]]; then
        exec "$dest"
    fi
)

install_jb
