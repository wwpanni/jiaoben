#!/usr/bin/env bash
# wwpanni/jiaoben: jb
# 安装或更新：bash <(curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh)
# 交互菜单：jb（修改需 root）；只读查询：jb --status
# 适用于 Linux（如 Debian、Ubuntu），开机需支持加载 /etc/sysctl.d/*.conf。
# BBR 只切换新 TCP 连接的默认算法，不改队列规则；IPv6 开关不代表有公网地址或路由。
# 关闭 IPv6 前请先用 IPv4 SSH 或主机控制台登录，sudo 等可能导致 SSH 环境信息丢失。

net=/proc/sys/net
ipv6_disable=/sys/module/ipv6/parameters/disable
conf_dir=/etc/sysctl.d
jb_entry=/usr/local/bin/jb
jb_path=''
# 只认正在运行的 jb，不根据启动菜单时的工作目录猜测安装位置。
if [[ ${BASH_SOURCE[0]##*/} == jb ]]; then
    jb_path=$(readlink -f -- "${BASH_SOURCE[0]}") || jb_path=''
fi
header='# Managed by jb (wwpanni/jiaoben)'

is_root() { (( EUID == 0 )); }

read_bbr() {
    cc=''
    if ! read -r cc 2>/dev/null < "$net/ipv4/tcp_congestion_control" || [[ ! $cc =~ ^[a-zA-Z0-9_-]+$ ]]; then
        cc=''
        bbr_status='无法读取 TCP 默认拥塞控制算法'
    elif [[ $cc == bbr* ]]; then
        bbr_status="已开启（TCP 默认算法：$cc）"
    else
        bbr_status="未开启（TCP 默认算法：$cc）"
    fi
}

read_ipv6() {
    local dir="$net/ipv6/conf" file value disabled=0
    v6_mode=unknown
    v6_status='不可用（请检查内核 IPv6 支持及启动参数）'
    if [[ -r $ipv6_disable && $(<"$ipv6_disable") == 1 ]]; then
        v6_status='内核已禁用（需移除 ipv6.disable=1 等限制后重启）'
        return
    fi
    [[ -d $dir ]] || return 0

    # all 的值不能代表每个接口；写入 all 又可能同时改变 default 和所有接口。
    v6_files=("$dir/all/disable_ipv6" "$dir/default/disable_ipv6")
    v6_values=()
    for file in "$dir"/*/disable_ipv6; do
        [[ $file == "${v6_files[0]}" || $file == "${v6_files[1]}" || ! -e $file ]] && continue
        v6_files+=("$file")
    done
    for file in "${v6_files[@]}"; do
        if ! read -r value 2>/dev/null < "$file" || [[ $value != [01] ]]; then
            v6_status='无法读取全部 IPv6 开关，未提供切换操作'
            return
        fi
        v6_values+=("$value")
        disabled=$((disabled + value))
    done
    if (( disabled == 0 )); then
        v6_mode=on; v6_status='已开启'
    elif (( disabled == ${#v6_files[@]} )); then
        v6_mode=off; v6_status='已关闭'
    else
        v6_mode=mixed; v6_status='部分开启（全局、默认或各接口的设置不一致）'
    fi
}

show_status() {
    read_bbr
    read_ipv6
    printf '\n  jb · Linux 网络管理\n  ──────────────────────────────\n  BBR   %s\n  IPv6  %s\n\n' "$bbr_status" "$v6_status"
}

confirm() {
    local answer
    printf '%s [y/N] ' "$1"
    if read -r answer && [[ $answer == [yY] || $answer == [yY][eE][sS] ]]; then
        return 0
    fi
    echo '已取消。'
    return 1
}

set_value() {
    local current
    read -r current < "$1" || return 1
    [[ $current == "$2" ]] || printf '%s\n' "$2" > "$1"
}

# 先准备独立的配置文件，再修改并验证运行值。失败时按 all → default → 接口顺序恢复。
apply_change() (
    local feature=$1 target=$2 config="$conf_dir/zz-net-$1.conf" tmp i changed=0
    local -a files before
    if [[ $feature == bbr ]]; then
        files=("$net/ipv4/tcp_congestion_control"); before=("$cc")
    else
        files=("${v6_files[@]}"); before=("${v6_values[@]}")
    fi

    mkdir -p -- "$conf_dir" || exit 1
    if [[ -L $config || -e $config ]] && ! is_managed "$config"; then
        echo "拒绝覆盖非本脚本管理的配置：$config" >&2
        exit 1
    fi
    tmp=$(mktemp "$config.XXXXXX") || exit 1
    cleanup() {
        [[ -e $tmp ]] || return 0  # 成功后临时文件已被原子重命名。
        if (( changed )); then
            echo '切换失败，正在恢复原设置。' >&2
            for i in "${!files[@]}"; do
                set_value "${files[i]}" "${before[i]}" || echo "未能恢复：${files[i]}" >&2
            done
        fi
        rm -f -- "${tmp:?}"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
    if [[ $feature == bbr ]]; then
        printf '%s\n# previous: %s\nnet.ipv4.tcp_congestion_control = %s\n' "$header" "$cc" "$target" > "$tmp" || exit 1
    else
        printf '%s\nnet.ipv6.conf.all.disable_ipv6 = %s\nnet.ipv6.conf.default.disable_ipv6 = %s\n' "$header" "$target" "$target" > "$tmp" || exit 1
    fi
    chmod 0644 "$tmp" || exit 1
    changed=1
    for i in "${!files[@]}"; do
        set_value "${files[i]}" "$target" || exit 1
    done
    for i in "${!files[@]}"; do
        [[ $(<"${files[i]}") == "$target" ]] || exit 1
    done
    mv -fT -- "$tmp" "$config" || exit 1
    echo "已生效，开机配置已保存至 $config。"
)

is_managed() {
    local first
    [[ -f $1 && ! -L $1 ]] && read -r first < "$1" &&
        [[ $first == "$header" || $first == '# Managed by net.sh' ]]
}

choose_algorithm() {
    local algorithms candidate
    read -r algorithms 2>/dev/null < "$net/ipv4/tcp_available_congestion_control" || return 1
    for candidate in "$@"; do
        if [[ -n $candidate && " $algorithms " == *" $candidate "* ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

toggle_bbr() {
    local target previous='' line config="$conf_dir/zz-net-bbr.conf" old=$cc
    if [[ $cc == bbr* ]]; then
        # 优先恢复开启前的算法；对于原本就开着 BBR 的主机，优先 cubic。
        if is_managed "$config"; then
            while read -r line; do
                if [[ $line == '# previous: '* ]]; then previous=${line#*: }; break; fi
            done < "$config"
        fi
        [[ $previous =~ ^[a-zA-Z0-9_-]+$ && $previous != bbr* ]] || previous=''
        if ! target=$(choose_algorithm "$previous" cubic reno); then
            echo '未找到可用的替代拥塞控制算法，未修改。' >&2
            return 1
        fi
        confirm "关闭 BBR，将 TCP 默认算法切换为 $target？" || return 0
    else
        confirm "开启 BBR，替换当前 TCP 默认算法 $cc？" || return 0
        if ! target=$(choose_algorithm bbr bbr3 bbr2); then
            if command -v modprobe >/dev/null; then modprobe tcp_bbr; fi
            if ! target=$(choose_algorithm bbr bbr3 bbr2); then
                echo 'BBR 不可用。请检查内核是否支持 tcp_bbr，以及主机是否允许加载模块。' >&2
                return 1
            fi
        fi
    fi
    read_bbr
    [[ $cc == "$old" ]] || { echo 'TCP 状态已变化，请重新选择。'; return 1; }
    apply_change bbr "$target"
}

set_ipv6() {
    local target=$1 old=$v6_mode action=开启
    if [[ $target == 1 ]]; then
        action=关闭
        if [[ ${SSH_CONNECTION:-} == *:* || ${SSH_CLIENT:-} == *:* ]]; then
            echo '检测到当前 SSH 使用 IPv6，已阻止关闭。请改用 IPv4 或主机控制台。' >&2
            return 1
        fi
        echo '警告：关闭会中断 IPv6 连接并移除 IPv6 地址。请确认可以通过 IPv4 或控制台登录。'
    fi
    confirm "确定${action}所有现有及新增接口的 IPv6？" || return 0
    read_ipv6
    [[ $v6_mode == "$old" ]] || { echo 'IPv6 状态已变化，请重新选择。'; return 1; }
    apply_change ipv6 "$target"
}

uninstall_jb() {
    local link=''
    if [[ -z $jb_path ]]; then
        echo '当前为临时运行，请执行已安装的 jb 再卸载。'
        return 1
    fi
    if [[ ! -e $jb_path && ! -L $jb_path ]]; then
        echo '未安装 jb，无需卸载。'
        return 1
    fi
    printf '将删除脚本：%s\n' "$jb_path"
    if [[ -L $jb_entry && $(readlink -- "$jb_entry") == "$jb_path" ]]; then
        link=$jb_entry
        printf '将移除全局链接：%s\n' "$link"
    fi
    echo '卸载会保留 BBR 和 IPv6 的当前设置及开机配置。'
    confirm '确定卸载 jb 脚本？' || return 1
    if [[ ${jb_path##*/} != jb || -L $jb_path || ! -f $jb_path ]] || ! grep -Fxq '# wwpanni/jiaoben: jb' "$jb_path"; then
        echo "无法确认 $jb_path 是本项目安装的脚本，已拒绝删除。" >&2
        return 1
    fi
    if ! rm -- "$jb_path"; then
        echo '卸载失败，请检查文件权限。' >&2
        return 1
    fi
    # 仅删除确认时列出且仍指向本次安装的链接，保留其他目录的新安装。
    if [[ -n $link && -L $link && $(readlink -- "$link") == "$jb_path" ]] && ! rm -- "$link"; then
        echo "脚本已删除，但未能移除全局链接：$link" >&2
        return 0
    fi
    echo 'jb 已卸载，网络设置未更改。'
}

usage() {
    printf '%s\n' 'jb · Linux 网络管理' \
        '  jb           打开菜单，切换 BBR 或 IPv6，按 9 卸载脚本（修改需 root）' \
        '  jb --status  只查看当前状态' \
        '  jb --help    显示帮助' \
        '  项目地址：https://github.com/wwpanni/jiaoben'
}

main() {
    local choice
    [[ $(uname -s) == Linux ]] || { echo '仅支持 Linux。' >&2; return 1; }
    if (( $# > 1 )); then usage >&2; return 2; fi
    case ${1:-} in
        --status) show_status; return 0 ;;
        -h|--help) usage; return 0 ;;
        '') ;;
        *) usage >&2; return 2 ;;
    esac
    while true; do
        show_status
        if [[ $cc == bbr* ]]; then
            echo '  1) 关闭 BBR'
        elif [[ -n $cc ]]; then
            echo '  1) 开启 BBR'
        fi
        case $v6_mode in
            on)    echo '  2) 关闭 IPv6' ;;
            off)   echo '  2) 开启 IPv6' ;;
            mixed) printf '  2) 全部开启 IPv6\n  3) 全部关闭 IPv6\n' ;;
        esac
        echo '  9) 卸载 jb 脚本'
        echo '  0) 退出'
        is_root || echo '  当前为只读模式，修改请使用 root 运行 jb。'
        printf '\n请选择（回车刷新）：'
        read -r choice || { echo; return 0; }
        case $choice in
            0|q|Q) return 0 ;;
            '') continue ;;
        esac
        if ! is_root; then echo '没有修改权限，请使用 root 运行。'; continue; fi
        if [[ $choice == 1 && -n $cc ]]; then
            toggle_bbr
        elif [[ $choice == 2 && ( $v6_mode == off || $v6_mode == mixed ) ]]; then
            set_ipv6 0
        elif [[ $choice == 2 && $v6_mode == on || $choice == 3 && $v6_mode == mixed ]]; then
            set_ipv6 1
        elif [[ $choice == 9 ]]; then
            uninstall_jb && return 0
        else
            echo '无效选项，请重新输入。'
        fi
    done
}

# bash <(curl ...) 直接使用标准输入；curl ... | bash 时从终端读取菜单选择。
if [[ -z ${BASH_SOURCE[0]:-} && ! -t 0 && $# == 0 ]]; then
    main "$@" </dev/tty
elif [[ -z ${BASH_SOURCE[0]:-} || ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
