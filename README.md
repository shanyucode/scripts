# shanvps.sh

轻量 Linux 服务器管理脚本，单文件、无遥测、无多余依赖，适配 Debian / Ubuntu / CentOS / Rocky / Alma / Fedora / Alpine / Arch 等主流发行版。

## 一键运行

建议使用 `root` 用户运行，首次运行会自动安装快捷命令 `k`（`/usr/local/bin/k`），后续直接输入 `k` 即可启动：

```bash
bash <(curl -sL https://raw.githubusercontent.com/shanyucode/scripts/master/shanvps.sh)
```

国内服务器如需通过 GitHub 代理加速（用于一键重装与 `ble.sh` 下载），可传入 `GH_PROXY` 环境变量：

```bash
GH_PROXY="https://ghfast.top/" bash <(curl -sL https://ghfast.top/https://raw.githubusercontent.com/shanyucode/scripts/master/shanvps.sh)
```

也可以下载到本地后直接运行：

```bash
curl -fsSL https://raw.githubusercontent.com/shanyucode/scripts/master/shanvps.sh -o shanvps.sh && chmod +x shanvps.sh
./shanvps.sh
```

## 核心功能

| 编号 | 功能 | 说明 |
| :--- | :--- | :--- |
| **1** | **系统信息** | 主机名、系统/内核/虚拟化、CPU/内存/Swap/磁盘、网卡总流量、BBR 算法、IPv4/IPv6、ISP、DNS、地理位置、时区与运行时长 |
| **2** | **更新系统** | 跨发行版一键更新（apt 含 dpkg 锁自动修复、dnf、yum、apk、pacman、zypper、opkg） |
| **3** | **一键重装** | 支持 Debian 10–13、Ubuntu 20.04–26.04、Rocky/Alma/Oracle 9–10、Fedora 43–44、CentOS 9–10、Alpine、Arch、Kali、openEuler、openSUSE、fnOS、Windows 等 |
| **4** | **一键调优** | 11 步一键初始化（详见下方） |
| **5** | **修改主机名** | 兼容 systemd 与 Alpine，带主机名格式校验，同步更新 `/etc/hostname` 与 `/etc/hosts` |
| **6** | **命令行美化** | 6 套彩色 `PS1` 提示符配色 + 恢复默认 + **类 Warp 智能补全与高亮（`ble.sh` + `bash-completion` + `fzf`）** + 一键卸载还原 |
| **7** | **密钥登录** | 生成 ed25519 密钥对、手动/GitHub/URL 导入公钥（严格公钥校验防误锁）、编辑/查看密钥，自动关闭密码登录并在重启前执行 `sshd -t` 校验 |
| **8** | **代理部署** | 一键部署 **VLESS-TCP-Reality-Vision**（官方 Xray-core）+ **Hysteria2**（官方 sing-box），支持单选/双选、端口占用检测、终端二维码扫码导入、更新官方内核与单协议/全部卸载 |

### 一键系统调优（选项 4）包含内容

1. 优化系统更新源并更新系统到最新（Armbian 自动保留原源）
2. 清理系统垃圾文件与过期日志
3. 设置虚拟内存 Swap：**自动设为物理内存的一半，最小保底 1G（1024M）**
4. 配置 SSH 端口（默认 `5522`，支持自定义或输入 `0` 保持当前端口不变，带占用检测、`sshd -t` 校验、Ubuntu `ssh.socket` 兼容及失败自动回滚）
5. 安装并启用 `fail2ban` 防御 SSH 暴力破解（自动同步当前 SSH 端口）
6. 放行入站端口（保留运行中 Docker 的 `FORWARD` 链并自动重载 `fail2ban`）
7. 设置系统时区为 `Asia/Shanghai`
8. 自动优化 DNS（兼容 `systemd-resolved` 软链接，国内 `223.5.5.5` / `183.60.83.19`，海外 `1.1.1.1` / `8.8.8.8`）
9. 设置网络为 IPv4 优先
10. 安装基础工具（`docker`、`wget`、`sudo`、`tar`、`unzip`、`socat`、`btop`、`htop`、`vim`）
11. 开启 BBR + FQ 并内置 Linux 内核网络参数自适应调优（统一写入 `/etc/sysctl.d/99-shanvps-optimize.conf`）

### 命令行美化快捷键（启用选项 6 → 8 后）

重新连接 SSH 或执行 `exec bash` 生效：

- `→` / `End`：采纳右侧灰色历史预测命令
- `Tab`：打开交互式补全菜单（方向键选择）
- `Ctrl+R`：`fzf` 模糊搜索历史命令
- `Ctrl+T`：`fzf` 模糊搜索文件

## 命令行子命令

除交互式菜单外，也支持直接传参执行：

```bash
k                                              # 打开交互式主菜单
k info                                         # 查看系统信息
k update                                       # 更新系统
k dd                                           # 一键重装系统
k tune                                         # 一条龙系统调优
k hostname                                     # 修改主机名
k beautify                                     # 命令行美化
k sshkey                                       # SSH 密钥交互菜单
k sshkey github <username>                     # 从 GitHub 导入公钥
k sshkey <url>                                 # 从 URL 导入公钥
k sshkey "<pubkey>"                            # 直接导入公钥
k proxy                                        # 节点代理管理菜单（支持单选 VLESS / 单选 Hy2 / 同时部署 / 卸载）
vlpt="" hypt="" k proxy install                # 无交互同时部署 VLESS-Reality + Hysteria2（随机端口）
vlpt="" k proxy install                        # 仅部署 VLESS-Reality（等同 k proxy install vless）
hypt="" k proxy install                        # 仅部署 Hysteria2（等同 k proxy install hy2）
vlpt=2053 hypt=8443 reym=apple.com k proxy install  # 指定端口与 SNI 部署
k proxy list                                   # 查看节点链接与 Base64 订阅
k proxy qr                                     # 查看节点二维码（终端直接扫码导入）
k proxy restart                                # 重启节点服务
k proxy update                                 # 更新 Xray & sing-box 官方内核
k proxy del [all|vless|hy2]                    # 卸载全部或单独卸载指定协议
k self-update                                  # 更新脚本到最新版本
k uninstall                                    # 卸载脚本快捷命令 (k)
```

## 外部依赖说明

脚本本身无任何遥测上报，大部分功能为纯本地执行；仅以下环节会访问公开网络服务：

- `ipinfo.io`：查询公网 IP、ISP 与国家/地区（信息查询、DNS/换源地区判断）
- `linuxmirrors.cn`：一条龙调优中的换源与 Docker 安装
- `bin456789/reinstall` & `leitbogioro/Tools`：一键重装系统
- `akinomyoga/ble.sh`：命令行美化中的 `ble.sh` 预编译包下载
- `XTLS/Xray-core` & `SagerNet/sing-box`：节点代理部署时从 GitHub 官方 Releases 下载内核二进制
- `github.com/<user>.keys`：仅在用户主动选择从 GitHub 导入 SSH 公钥时访问
