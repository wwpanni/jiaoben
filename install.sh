#!/usr/bin/env bash
# 安装或更新 jb。只替换本项目的命令，不修改网络设置。

install_jb() (
    set -e
    local url='https://raw.githubusercontent.com/wwpanni/jiaoben/main/jb.sh'
    local bin_dir=/usr/local/bin dest tmp
    dest="$bin_dir/jb"
    [[ $(uname -s) == Linux ]] || { echo '仅支持 Linux。' >&2; exit 1; }
    (( EUID == 0 )) || { echo '安装需要 root 权限，请先执行 sudo -i。' >&2; exit 1; }
    command -v curl >/dev/null || { echo '请先安装 curl。' >&2; exit 1; }

    mkdir -p -- "$bin_dir"
    if [[ -L $dest || -e $dest ]]; then
        if [[ -L $dest || ! -f $dest ]] || ! grep -Fxq '# wwpanni/jiaoben: jb' "$dest"; then
            echo "已有其他程序占用 $dest，已停止安装。" >&2
            exit 1
        fi
    fi

    tmp=$(mktemp "$bin_dir/.jb.XXXXXX")
    trap 'rm -f -- "${tmp:?}"' EXIT
    trap 'exit 1' HUP INT TERM
    echo '正在下载 jb…'
    curl -fsSL --retry 2 --connect-timeout 10 --max-time 60 "$url" -o "$tmp"
    if ! grep -Fxq '# wwpanni/jiaoben: jb' "$tmp" || ! bash -n "$tmp"; then
        echo '下载的文件不是有效的 jb 脚本，未替换原命令。' >&2
        exit 1
    fi
    chmod 0755 "$tmp"
    mv -fT -- "$tmp" "$dest"
    trap - EXIT
    echo '安装完成。以后输入 jb 打开菜单，输入 jb --status 查看状态。'
    if [[ -t 0 ]]; then
        exec "$dest"
    fi
)

install_jb
