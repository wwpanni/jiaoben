# Linux Net Tune

Linux BBR 加速与 IPv6 一键切换工具，一个纯 Bash 编写的交互式脚本，适合 VPS 和自建服务器使用。

安装后的命令行入口为 **`jb`**。

## 功能特性

- **BBR 自动检测**
  - 未开启时显示「一键开启 BBR」
  - 已开启时显示「一键关闭 BBR」
- **IPv6 自动检测**
  - 已启用时显示「一键关闭 IPv6」
  - 已关闭时显示「一键开启 IPv6」
- **交互式菜单**：根据当前状态动态显示可执行操作
- **持久化配置**：修改写入 `/etc/sysctl.d/`，重启后仍然生效
- **操作前确认**：关闭 IPv6 前提示可能导致的远程连接中断风险
- **即装即用**：支持一键安装脚本和检查状态命令

## 一键安装

以下命令会下载安装脚本，将主程序安装到 `/usr/local/bin/jb`，然后自动启动交互式菜单。

使用 `curl`：

```bash
curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh | sudo bash
```

使用 `wget`：

```bash
wget -qO- https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh | sudo bash
```

只安装、不自动启动：

```bash
curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh | sudo bash -s -- --no-run
```

安装完成后：

```bash
sudo jb
```

如果提示找不到命令，可以直接指定完整路径：

```bash
sudo /usr/local/bin/jb
```

### 不安装，直接运行

```bash
curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/net-tune.sh -o /tmp/net-tune.sh && sudo bash /tmp/net-tune.sh
```

或者使用 `wget`：

```bash
wget -qO /tmp/net-tune.sh https://raw.githubusercontent.com/wwpanni/jiaoben/main/net-tune.sh && sudo bash /tmp/net-tune.sh
```

## 使用说明

运行后会看到类似下面的交互菜单：

```text
================= 一键网络管理工具 =================

==================== 网络状态 ====================
  BBR 加速 : 未开启 (当前: cubic)
  IPv6     : 已启用
==================================================

可选操作：
  1) 一键开启 BBR
  2) 一键关闭 IPv6
  r) 刷新状态
  0) 退出

请选择 [0-2/r]:
```

操作说明：

- 输入 `1`：开启或关闭 BBR（根据当前状态自动切换）
- 输入 `2`：开启或关闭 IPv6（根据当前状态自动切换）
- 输入 `r`：重新检测当前状态
- 输入 `0`：退出脚本

只查看状态，不需要 root 权限：

```bash
jb --status
```

查看帮助：

```bash
jb --help
```

## 工作原理

### BBR

- 读取 `net.ipv4.tcp_congestion_control` 判断是否正在使用 BBR
- 开启时写入并应用 `net.ipv4.tcp_congestion_control = bbr`
- 关闭时切换到 `cubic`；如果内核没有 `cubic`，则切换到 `reno`
- 对新建 TCP 连接生效，已有连接会在重新建立后使用新算法
- 只修改 TCP 拥塞控制算法，不修改 qdisc、防火墙或路由

持久化配置文件：

```text
/etc/sysctl.d/99-net-tune-bbr.conf
```

### IPv6

- 读取 `/proc/sys/net/ipv6/conf/all/disable_ipv6` 和 `default` 参数判断状态
- 修改时同步作用于现有网络接口和 loopback
- 重启后通过独立配置文件恢复设置

持久化配置文件：

```text
/etc/sysctl.d/99-net-tune-ipv6.conf
```

涉及的主要参数：

```text
net.ipv6.conf.all.disable_ipv6
net.ipv6.conf.default.disable_ipv6
net.ipv6.conf.lo.disable_ipv6
```

## 运行要求

- Linux 系统
- Bash
- 修改配置需要 root 权限
- 系统能够读取 `/proc/sys` 并执行 `sysctl`
- 开启 BBR 需要内核支持（通常为 Linux 4.9 及以上）
- 开启 IPv6 需要内核提供 IPv6 栈；如果启动参数包含 `ipv6.disable=1`，需要先移除并重启
- 一键安装脚本需要 `curl` 或 `wget`

## 注意事项

- **谨慎关闭 IPv6**：关闭 IPv6 会立即禁用所有接口上的 IPv6，如果你当前通过 IPv6 连接服务器，连接可能直接断开。
- **BBR 不会保证提升速度**：实际效果取决于内核版本、线路质量和网络环境。
- **配置文件冲突**：如果系统中还有其他配置在 `99-net-tune-*.conf` 之后设置同名 `sysctl` 参数，重启后可能覆盖本工具的设置。
- **不影响已有网络配置**：本工具不会修改防火墙、网卡配置文件或 NetworkManager/Netplan 配置。
- **保持分支名称一致**：一键安装链接默认使用 `main` 分支，如果你的仓库默认分支是 `master`，请同步修改链接和 `NET_TUNE_BRANCH`。

## 安装脚本环境变量

需要自定义下载地址或安装位置时，可以在运行 `install.sh` 时设置以下环境变量：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `NET_TUNE_REPO` | `wwpanni/jiaoben` | GitHub 仓库，格式为 `用户名/仓库名` |
| `NET_TUNE_BRANCH` | `main` | 下载分支 |
| `NET_TUNE_RAW_BASE` | `https://raw.githubusercontent.com/REPO/BRANCH` | 自定义 Raw 基础地址，优先级高于前两项 |
| `NET_TUNE_INSTALL_PATH` | `/usr/local/bin/jb` | 主程序安装路径 |

例如安装到自定义目录：

```bash
curl -fsSL https://raw.githubusercontent.com/wwpanni/jiaoben/main/install.sh | sudo NET_TUNE_INSTALL_PATH=/opt/jb bash
```

## 卸载与恢复

建议先通过菜单把 BBR 和 IPv6 恢复到所需状态，再删除文件和程序：

```bash
sudo rm -f /usr/local/bin/jb
sudo rm -f /etc/sysctl.d/99-net-tune-bbr.conf
sudo rm -f /etc/sysctl.d/99-net-tune-ipv6.conf
```

只删除配置文件不会自动恢复当前内核参数；如果需要立即恢复，请在卸载前通过菜单操作，或手动修改对应的 `sysctl` 参数。

## 项目结构

```text
.
├── README.md
├── install.sh
└── net-tune.sh
```
