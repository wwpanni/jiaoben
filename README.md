# jb · Linux 网络管理脚本

输入 `jb` 查看主机的 **BBR** 和 **IPv6** 状态，根据菜单提示开启或关闭。无需安装面板，安装后可离线使用。

## 一键安装 / 更新

在 Debian、Ubuntu 等 Linux 主机上使用 **root 的 Bash 终端**执行以下命令。需要 `curl`；普通用户可先执行 `sudo -i`。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh)
```

安装到 `/usr/local/bin/jb`，在交互终端中会自动打开菜单。以后更新时重复执行同一条命令即可。安装或更新本身不会切换网络设置。

## 日常使用

```bash
jb             # 打开交互菜单
jb --status    # 只看状态，不修改配置
jb --help      # 查看帮助
```

不想安装？临时运行一次：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/jb.sh)
```

### 菜单示例

```text
  jb · Linux 网络管理
  ──────────────────────────────
  BBR   未开启（TCP 默认算法：cubic）
  IPv6  已开启

  1) 开启 BBR
  2) 关闭 IPv6
  9) 卸载 jb 脚本
  0) 退出

请选择（回车刷新）：
```

菜单随实际状态变化。输入数字，再输入 `y` 确认；确认时直接回车会取消。普通用户只能查看，修改需 root 权限。

- **BBR**：按主机的 TCP 默认拥塞控制算法判断。开启时会按需尝试加载 `tcp_bbr`；关闭时优先恢复之前的算法，否则尝试 `cubic`、`reno`。影响新建 TCP 连接，不切换队列规则。
- **IPv6**：检查全局、默认和各接口开关。状态不一致时，可选 `2` 全部开启或 `3` 全部关闭。开启协议栈不会自动获得公网 IPv6 地址或路由。

> **远程操作前请确认有 IPv4 SSH 或控制台可用。** 关闭 IPv6 会移除 IPv6 地址并中断相关连接。脚本检测到当前 SSH 使用 IPv6 时会阻止关闭，但 `sudo`、`tmux` 等环境可能缺少或保留旧的 SSH 信息。重新开启后，静态地址和路由可能需要另外恢复。

## 配置与卸载

切换成功后立即生效，并按功能分别写入 `/etc/sysctl.d/zz-net-bbr.conf` 和 `/etc/sysctl.d/zz-net-ipv6.conf`。系统启动时需加载 `sysctl.d`；网络管理器或其他配置可能覆盖这些设置，重启后可用 `jb --status` 核对。受限容器、缺少内核模块或内核启动参数 `ipv6.disable=1` 可能使开关不可用。

### 交互卸载

以 root 运行 `jb`，选择 **`9) 卸载 jb 脚本`**，输入 `y` 确认，或直接回车取消。卸载成功后自动退出。如果旧版菜单没有选项 `9`，先重新执行上方的一键安装命令更新。

卸载只删除本项目安装的 `/usr/local/bin/jb`，**保留 BBR、IPv6 的当前设置和开机配置**。不会删除同名的其他程序或符号链接。

如需调整网络状态，请先通过 `jb` 切换到所需状态，再卸载。项目地址：[wwpanni/jiaoben](https://github.com/wwpanni/jiaoben)。
