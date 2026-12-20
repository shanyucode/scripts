#!/usr/bin/env bash
# shanvps - 轻量 Linux 服务器管理脚本（无遥测、无冗余依赖）

sh_v="1.2.1"

# ======================== 颜色定义 ========================
gl_hui='\e[37m'
gl_hong='\033[31m'
gl_lv='\033[32m'
gl_huang='\033[33m'
gl_lan='\033[34m'
gl_bai='\033[0m'
gl_kjlan='\033[96m'

# ======================== 全局配置 ========================
# 国内机器可通过环境变量 GH_PROXY 指定 GitHub 反代前缀（如 "https://ghfast.top/"）
gh_proxy="${GH_PROXY:-https://}"
gh_https_url="https://"
SCRIPT_URL="${gh_proxy}raw.githubusercontent.com/shanyucode/scripts/master/shanvps.sh"
SHORTCUT_BIN="/usr/local/bin/k"

# ======================== 基础公共函数 ========================
APT_UPDATED=0

break_end() {
	if [ "${1:-0}" -eq 0 ]; then
		echo -e "${gl_lv}操作完成${gl_bai}"
	elif [ "$1" -eq 130 ]; then
		echo "已取消操作"
	else
		echo -e "${gl_hong}操作失败，请检查上方错误${gl_bai}"
	fi
	echo "按任意键继续..."
	read -n 1 -s -r -p ""
	echo ""
	clear
}

root_use() {
	if [ "$EUID" -ne 0 ]; then
		echo -e "${gl_huang}提示: ${gl_bai}该功能需要 root 用户才能运行！"
		return 1
	fi
	return 0
}

pkg_is_installed() {
	local pkg="$1"
	case "$pkg" in
		xz-utils|xz)      command -v xz &>/dev/null ;;
		e2fsprogs)        command -v chattr &>/dev/null ;;
		cron|cronie|dcron) command -v crontab &>/dev/null ;;
		openssh-server|openssh) command -v sshd &>/dev/null ;;
		rsyslog)          command -v rsyslogd &>/dev/null ;;
		fail2ban)         command -v fail2ban-client &>/dev/null ;;
		qrencode|libqrencode-tools) command -v qrencode &>/dev/null ;;
		tzdata)           [ -d /usr/share/zoneinfo ] ;;
		bash-completion)  [ -f /usr/share/bash-completion/bash_completion ] ;;
		*)                command -v "$pkg" &>/dev/null ;;
	esac
}

install() {
	if [ $# -eq 0 ]; then
		echo "未提供软件包参数!"
		return 1
	fi

	for package in "$@"; do
		if ! pkg_is_installed "$package"; then
			echo -e "${gl_kjlan}正在安装 $package...${gl_bai}"
			if command -v dnf &>/dev/null; then
				dnf install -y epel-release >/dev/null 2>&1 || true
				dnf install -y "$package" || return 1
			elif command -v yum &>/dev/null; then
				yum install -y epel-release >/dev/null 2>&1 || true
				yum install -y "$package" || return 1
			elif command -v apt &>/dev/null; then
				if [ "$APT_UPDATED" -eq 0 ]; then
					DEBIAN_FRONTEND=noninteractive apt update -y && APT_UPDATED=1
				fi
				DEBIAN_FRONTEND=noninteractive apt install -y "$package" || return 1
			elif command -v apk &>/dev/null; then
				apk update
				apk add "$package" || return 1
			elif command -v pacman &>/dev/null; then
				pacman -S --noconfirm "$package" || return 1
			elif command -v zypper &>/dev/null; then
				zypper install -y "$package" || return 1
			elif command -v opkg &>/dev/null; then
				opkg update
				opkg install "$package" || return 1
			elif command -v pkg &>/dev/null; then
				pkg install -y "$package" || return 1
			else
				echo "未知的包管理器!"
				return 1
			fi
		fi
	done
}

get_local_ip() {
	ip route get 8.8.8.8 2>/dev/null | grep -oP 'src \K[^ ]+' || \
	hostname -I 2>/dev/null | awk '{print $1}' || \
	ifconfig 2>/dev/null | grep -E 'inet [0-9]' | grep -v '127.0.0.1' | awk '{print $2}' | head -n1
}

fetch_ip_metadata() {
	local v4_file v6_file ipinfo
	v4_file=$(mktemp /tmp/shanvps-ip4.XXXXXX) || return 1
	v6_file=$(mktemp /tmp/shanvps-ip6.XXXXXX) || { rm -f "$v4_file"; return 1; }

	curl -fsSL4 --max-time 3 https://ipinfo.io -o "$v4_file" 2>/dev/null &
	local pid4=$!
	curl -fsSL6 --max-time 2 https://v6.ipinfo.io/ip -o "$v6_file" 2>/dev/null &
	local pid6=$!
	wait "$pid4" 2>/dev/null || true
	wait "$pid6" 2>/dev/null || true

	ipinfo=$(cat "$v4_file" 2>/dev/null)
	ipv6_address=$(tr -d '\r\n ' < "$v6_file" 2>/dev/null)
	rm -f "$v4_file" "$v6_file"

	public_ip=$(echo "$ipinfo" | awk -F'"' '/"ip"/{print $4; exit}')
	ip_country=$(echo "$ipinfo" | awk -F'"' '/"country"/{print $4; exit}')
	ip_city=$(echo "$ipinfo" | awk -F'"' '/"city"/{print $4; exit}')
	isp_info=$(echo "$ipinfo" | awk -F'"' '/"org"/{print $4; exit}')

	if echo "$isp_info" | grep -Eiq 'CHINANET|mobile|unicom|telecom'; then
		ipv4_address=$(get_local_ip)
	else
		ipv4_address="${public_ip:-$(get_local_ip)}"
	fi
}

ip_address() {
	fetch_ip_metadata
}

output_status() {
	local output
	output=$(awk 'BEGIN { rx_total = 0; tx_total = 0 }
		$1 ~ /^(eth|ens|enp|eno|enx|enX|venet|bond|wlan|wlp)[0-9a-zA-Z]+/ {
			rx_total += $2
			tx_total += $10
		}
		END {
			rx_units = "Bytes";
			tx_units = "Bytes";
			if (rx_total > 1024) { rx_total /= 1024; rx_units = "K"; }
			if (rx_total > 1024) { rx_total /= 1024; rx_units = "M"; }
			if (rx_total > 1024) { rx_total /= 1024; rx_units = "G"; }

			if (tx_total > 1024) { tx_total /= 1024; tx_units = "K"; }
			if (tx_total > 1024) { tx_total /= 1024; tx_units = "M"; }
			if (tx_total > 1024) { tx_total /= 1024; tx_units = "G"; }

			printf("%.2f%s %.2f%s\n", rx_total, rx_units, tx_total, tx_units);
		}' /proc/net/dev)

	rx=$(echo "$output" | awk '{print $1}')
	tx=$(echo "$output" | awk '{print $2}')
}

current_timezone() {
	if grep -q 'Alpine' /etc/issue 2>/dev/null; then
		date +"%Z %z"
	else
		timedatectl 2>/dev/null | grep "Time zone" | awk '{print $3}'
	fi
}

set_timedate() {
	local shiqu="$1"
	if grep -q 'Alpine' /etc/issue 2>/dev/null; then
		install tzdata || return 1
		cp "/usr/share/zoneinfo/${shiqu}" /etc/localtime
		hwclock --systohc 2>/dev/null || true
	else
		timedatectl set-timezone "${shiqu}"
	fi
}

fix_dpkg() {
	pkill -9 -x 'apt|apt-get|dpkg' >/dev/null 2>&1 || true
	rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock
	DEBIAN_FRONTEND=noninteractive dpkg --configure -a
}

restart_ssh() {
	if command -v apk >/dev/null 2>&1; then
		service sshd restart >/dev/null 2>&1 || rc-service sshd restart >/dev/null 2>&1
	elif command -v systemctl >/dev/null 2>&1; then
		if systemctl is-active --quiet ssh.socket 2>/dev/null; then
			systemctl daemon-reload
			systemctl restart ssh.socket ssh.service
		elif systemctl cat ssh.service >/dev/null 2>&1; then
			systemctl restart ssh.service
		else
			systemctl restart sshd.service
		fi
	else
		service ssh restart >/dev/null 2>&1 || service sshd restart >/dev/null 2>&1
	fi
}

# ======================== 1. 查看系统信息 ========================
linux_info() {
	clear
	echo -e "${gl_kjlan}正在查询系统信息……${gl_bai}"

	# 并发采样 CPU 占用与网络元数据，整体耗时缩短至 ~1 秒
	local cpu_tmp
	cpu_tmp=$(mktemp /tmp/shanvps-cpu.XXXXXX) || return 1
	awk '{u=$2+$4; t=$2+$4+$5; if (NR==1){u1=u; t1=t;} else { dt=t-t1; if (dt > 0) printf "%.0f\n", (($2+$4-u1) * 100 / dt); else print 0 }}' \
		<(grep 'cpu ' /proc/stat) <(sleep 1; grep 'cpu ' /proc/stat) > "$cpu_tmp" 2>/dev/null &
	local cpu_pid=$!

	fetch_ip_metadata

	wait "$cpu_pid" 2>/dev/null || true
	local cpu_info cpu_usage_percent cpu_cores cpu_freq mem_info disk_info
	cpu_usage_percent=$(cat "$cpu_tmp" 2>/dev/null)
	rm -f "$cpu_tmp"
	[ -z "$cpu_usage_percent" ] && cpu_usage_percent="0"

	cpu_info=$(LC_ALL=C lscpu 2>/dev/null | awk -F': +' '/^Model name:/ {print $2; exit}')
	[ -z "$cpu_info" ] && cpu_info=$(awk -F': +' '/^(model name|Hardware|Model|Processor)/ {print $2; exit}' /proc/cpuinfo 2>/dev/null)
	[ -z "$cpu_info" ] && cpu_info=$(uname -m)

	cpu_cores=$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)
	cpu_freq=$(grep "MHz" /proc/cpuinfo 2>/dev/null | head -n 1 | awk '{printf "%.1f GHz", $4/1000}')
	if [ -z "$cpu_freq" ] && [ -r /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq ]; then
		cpu_freq=$(awk '{printf "%.1f GHz", $1/1000000}' /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2>/dev/null)
	fi
	if [ -z "$cpu_freq" ]; then
		cpu_freq=$(LC_ALL=C lscpu 2>/dev/null | awk -F': +' '/^CPU max MHz:/ {printf "%.1f GHz", $2/1000; exit}')
	fi
	[ -z "$cpu_freq" ] && cpu_freq="N/A"

	mem_info=$(free -b 2>/dev/null | awk 'NR==2{if($2>0) printf "%.2f/%.2fM (%.2f%%)", $3/1024/1024, $2/1024/1024, $3*100/$2; else print "N/A"}')
	[ -z "$mem_info" ] && mem_info=$(free -m 2>/dev/null | awk 'NR==2{if($2>0) printf "%d/%dM (%.2f%%)", $3, $2, $3*100/$2; else print "N/A"}')
	disk_info=$(df -h | awk '$NF=="/"{printf "%s/%s (%s)", $3, $2, $5}')

	local country="$ip_country" city="$ip_city" isp_org="$isp_info"

	local load dns_addresses cpu_arch hostname kernel_version virt_type
	load=$(uptime | awk '{print $(NF-2), $(NF-1), $NF}')
	dns_addresses=$(awk '/^nameserver/{printf "%s ", $2} END {print ""}' /etc/resolv.conf)
	cpu_arch=$(uname -m)
	hostname=$(uname -n)
	kernel_version=$(uname -r)

	virt_type=$(systemd-detect-virt 2>/dev/null) || true
	if [ "$virt_type" = "none" ]; then
		virt_type="物理机"
	elif [ -z "$virt_type" ]; then
		virt_type=$(LC_ALL=C lscpu 2>/dev/null | awk -F': +' '/^Hypervisor vendor:/ {print $2; exit}')
	fi

	local congestion_algorithm queue_algorithm os_info current_time swap_info runtime timezone tcp_count udp_count
	congestion_algorithm=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
	queue_algorithm=$(sysctl -n net.core.default_qdisc 2>/dev/null)
	os_info=$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d '=' -f2 | tr -d '"')

	output_status

	current_time=$(date "+%Y-%m-%d %I:%M %p")
	swap_info=$(free -m | awk 'NR==3{used=$3; total=$2; if (total == 0) {percentage=0} else {percentage=used*100/total}; printf "%dM/%dM (%d%%)", used, total, percentage}')
	runtime=$(awk -F. '{run_days=int($1 / 86400);run_hours=int(($1 % 86400) / 3600);run_minutes=int(($1 % 3600) / 60); if (run_days > 0) printf("%d天 ", run_days); if (run_hours > 0) printf("%d时 ", run_hours); printf("%d分\n", run_minutes)}' /proc/uptime)
	timezone=$(current_timezone)
	tcp_count=$(ss -Ht 2>/dev/null | wc -l)
	udp_count=$(ss -Hu 2>/dev/null | wc -l)

	clear
	echo -e "系统信息查询"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}主机名:         ${gl_bai}$hostname"
	echo -e "${gl_kjlan}系统版本:       ${gl_bai}$os_info"
	echo -e "${gl_kjlan}Linux版本:      ${gl_bai}$kernel_version"
	echo -e "${gl_kjlan}主机虚拟化类型: ${gl_bai}${virt_type:-未知}"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}CPU架构:        ${gl_bai}$cpu_arch"
	echo -e "${gl_kjlan}CPU型号:        ${gl_bai}$cpu_info"
	echo -e "${gl_kjlan}CPU核心数:      ${gl_bai}$cpu_cores"
	echo -e "${gl_kjlan}CPU频率:        ${gl_bai}$cpu_freq"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}CPU占用:        ${gl_bai}$cpu_usage_percent%"
	echo -e "${gl_kjlan}系统负载:       ${gl_bai}$load"
	echo -e "${gl_kjlan}TCP|UDP连接数:  ${gl_bai}$tcp_count|$udp_count"
	echo -e "${gl_kjlan}物理内存:       ${gl_bai}$mem_info"
	echo -e "${gl_kjlan}虚拟内存:       ${gl_bai}$swap_info"
	echo -e "${gl_kjlan}硬盘占用:       ${gl_bai}$disk_info"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}总接收:         ${gl_bai}$rx"
	echo -e "${gl_kjlan}总发送:         ${gl_bai}$tx"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}网络算法:       ${gl_bai}$congestion_algorithm $queue_algorithm"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}运营商:         ${gl_bai}$isp_org"
	if [ -n "$ipv4_address" ]; then
		echo -e "${gl_kjlan}IPv4地址:       ${gl_bai}$ipv4_address"
	fi
	if [ -n "$ipv6_address" ]; then
		echo -e "${gl_kjlan}IPv6地址:       ${gl_bai}$ipv6_address"
	fi
	echo -e "${gl_kjlan}DNS地址:        ${gl_bai}$dns_addresses"
	echo -e "${gl_kjlan}地理位置:       ${gl_bai}$country $city"
	echo -e "${gl_kjlan}系统时间:       ${gl_bai}$timezone $current_time"
	echo -e "${gl_kjlan}-------------"
	echo -e "${gl_kjlan}运行时长:       ${gl_bai}$runtime"
	echo
}

# ======================== 2. 更新系统 ========================
linux_update() {
	root_use || return 1
	echo -e "${gl_kjlan}正在系统更新...${gl_bai}"
	if command -v dnf &>/dev/null; then
		dnf -y update
	elif command -v yum &>/dev/null; then
		yum -y update
	elif command -v apt &>/dev/null; then
		fix_dpkg
		DEBIAN_FRONTEND=noninteractive apt update -y
		DEBIAN_FRONTEND=noninteractive apt full-upgrade -y
	elif command -v apk &>/dev/null; then
		apk update && apk upgrade
	elif command -v pacman &>/dev/null; then
		pacman -Syu --noconfirm
	elif command -v zypper &>/dev/null; then
		zypper refresh && zypper update -y
	elif command -v opkg &>/dev/null; then
		opkg update
	else
		echo "未知的包管理器!"
		return 1
	fi
}

linux_clean() {
	echo -e "${gl_kjlan}正在系统清理...${gl_bai}"
	if command -v dnf &>/dev/null; then
		rpm --rebuilddb
		dnf autoremove -y
		dnf clean all
		dnf makecache
		journalctl --rotate 2>/dev/null || true
		journalctl --vacuum-time=1s 2>/dev/null || true
		journalctl --vacuum-size=500M 2>/dev/null || true
	elif command -v yum &>/dev/null; then
		rpm --rebuilddb
		yum autoremove -y
		yum clean all
		yum makecache
		journalctl --rotate 2>/dev/null || true
		journalctl --vacuum-time=1s 2>/dev/null || true
		journalctl --vacuum-size=500M 2>/dev/null || true
	elif command -v apt &>/dev/null; then
		fix_dpkg
		apt autoremove --purge -y
		apt clean -y
		apt autoclean -y
		journalctl --rotate 2>/dev/null || true
		journalctl --vacuum-time=1s 2>/dev/null || true
		journalctl --vacuum-size=500M 2>/dev/null || true
	elif command -v apk &>/dev/null; then
		apk cache clean
		rm -rf /var/log/* /var/cache/apk/* /tmp/*
	elif command -v pacman &>/dev/null; then
		local orphans
		orphans=$(pacman -Qdtq 2>/dev/null || true)
		[ -n "$orphans" ] && pacman -Rns $orphans --noconfirm
		pacman -Scc --noconfirm
		journalctl --rotate 2>/dev/null || true
		journalctl --vacuum-time=1s 2>/dev/null || true
		journalctl --vacuum-size=500M 2>/dev/null || true
	elif command -v zypper &>/dev/null; then
		zypper clean --all
		zypper refresh
		journalctl --rotate 2>/dev/null || true
		journalctl --vacuum-time=1s 2>/dev/null || true
		journalctl --vacuum-size=500M 2>/dev/null || true
	elif command -v opkg &>/dev/null; then
		rm -rf /var/log/* /tmp/*
	elif command -v pkg &>/dev/null; then
		pkg autoremove -y
		pkg clean -y
		rm -rf /var/log/* /tmp/*
	else
		echo "未知的包管理器!"
		return 1
	fi
}

# ======================== 3. 一键重装系统 ========================
dd_xitong() {
	root_use || return 1

	dd_xitong_MollyLau() {
		wget --no-check-certificate -qO InstallNET.sh "${gh_proxy}raw.githubusercontent.com/leitbogioro/Tools/master/Linux_reinstall/InstallNET.sh" && chmod a+x InstallNET.sh
	}

	dd_xitong_bin456789() {
		install curl || return 1
		curl -fsSL -O "${gh_proxy}raw.githubusercontent.com/bin456789/reinstall/main/reinstall.sh"
	}

	dd_xitong_1() {
		echo -e "重装后初始用户名: ${gl_huang}root${gl_bai}  初始密码: ${gl_huang}LeitboGi0ro${gl_bai}  初始端口: ${gl_huang}22${gl_bai}"
		echo -e "${gl_huang}重装后请及时修改初始密码，防止暴力入侵。命令行输入 passwd 修改密码${gl_bai}"
		echo -e "按任意键继续（Ctrl+C 取消）..."
		read -n 1 -s -r -p ""
		echo ""
		install wget && dd_xitong_MollyLau
	}

	dd_xitong_2() {
		echo -e "重装后初始用户名: ${gl_huang}Administrator${gl_bai}  初始密码: ${gl_huang}Teddysun.com${gl_bai}  初始端口: ${gl_huang}3389${gl_bai}"
		echo -e "按任意键继续（Ctrl+C 取消）..."
		read -n 1 -s -r -p ""
		echo ""
		install wget && dd_xitong_MollyLau
	}

	dd_xitong_3() {
		echo -e "重装后初始用户名: ${gl_huang}root${gl_bai}  初始密码: ${gl_huang}123@@@${gl_bai}  初始端口: ${gl_huang}22${gl_bai}"
		echo -e "按任意键继续（Ctrl+C 取消）..."
		read -n 1 -s -r -p ""
		echo ""
		dd_xitong_bin456789
	}

	dd_xitong_4() {
		echo -e "重装后初始用户名: ${gl_huang}Administrator${gl_bai}  初始密码: ${gl_huang}123@@@${gl_bai}  初始端口: ${gl_huang}3389${gl_bai}"
		echo -e "按任意键继续（Ctrl+C 取消）..."
		read -n 1 -s -r -p ""
		echo ""
		dd_xitong_bin456789
	}

	while true; do
		clear
		echo "重装系统"
		echo "--------------------------------"
		echo -e "${gl_hong}注意: ${gl_bai}重装有风险失联，不放心者慎用。重装预计花费15分钟，请提前备份数据。"
		echo -e "${gl_hui}基于 bin456789/reinstall 与 leitbogioro/Tools${gl_bai}"
		echo "------------------------"
		echo "1. Debian 13                  2. Debian 12"
		echo "3. Debian 11                  4. Debian 10"
		echo "------------------------"
		echo "11. Ubuntu 26.04              12. Ubuntu 24.04"
		echo "13. Ubuntu 22.04              14. Ubuntu 20.04"
		echo "------------------------"
		echo "21. Rocky Linux 10            22. Rocky Linux 9"
		echo "23. Alma Linux 10             24. Alma Linux 9"
		echo "25. Oracle Linux 10           26. Oracle Linux 9"
		echo "27. Fedora Linux 44           28. Fedora Linux 43"
		echo "29. CentOS 10                 30. CentOS 9"
		echo "------------------------"
		echo "31. Alpine Linux              32. Arch Linux"
		echo "33. Kali Linux                34. openEuler"
		echo "35. openSUSE Tumbleweed       36. fnOS 飞牛公测版"
		echo "------------------------"
		echo "41. Windows 11                42. Windows 10"
		echo "43. Windows 7                 44. Windows Server 2025"
		echo "45. Windows Server 2022       46. Windows Server 2019"
		echo "47. Windows 11 ARM"
		echo "------------------------"
		echo "0. 返回主菜单"
		echo "------------------------"
		read -e -p "请选择要重装的系统: " sys_choice
		case "$sys_choice" in
			1)  dd_xitong_3 && bash reinstall.sh debian 13 && reboot && exit ;;
			2)  dd_xitong_3 && bash reinstall.sh debian 12 && reboot && exit ;;
			3)  dd_xitong_3 && bash reinstall.sh debian 11 && reboot && exit ;;
			4)  dd_xitong_3 && bash reinstall.sh debian 10 && reboot && exit ;;
			11) dd_xitong_3 && bash reinstall.sh ubuntu 26.04 && reboot && exit ;;
			12) dd_xitong_3 && bash reinstall.sh ubuntu 24.04 && reboot && exit ;;
			13) dd_xitong_3 && bash reinstall.sh ubuntu 22.04 && reboot && exit ;;
			14) dd_xitong_3 && bash reinstall.sh ubuntu 20.04 && reboot && exit ;;
			21) dd_xitong_3 && bash reinstall.sh rocky && reboot && exit ;;
			22) dd_xitong_3 && bash reinstall.sh rocky 9 && reboot && exit ;;
			23) dd_xitong_3 && bash reinstall.sh almalinux && reboot && exit ;;
			24) dd_xitong_3 && bash reinstall.sh almalinux 9 && reboot && exit ;;
			25) dd_xitong_3 && bash reinstall.sh oracle && reboot && exit ;;
			26) dd_xitong_3 && bash reinstall.sh oracle 9 && reboot && exit ;;
			27) dd_xitong_3 && bash reinstall.sh fedora 44 && reboot && exit ;;
			28) dd_xitong_3 && bash reinstall.sh fedora 43 && reboot && exit ;;
			29) dd_xitong_3 && bash reinstall.sh centos 10 && reboot && exit ;;
			30) dd_xitong_3 && bash reinstall.sh centos 9 && reboot && exit ;;
			31) dd_xitong_1 && bash InstallNET.sh -alpine && reboot && exit ;;
			32) dd_xitong_3 && bash reinstall.sh arch && reboot && exit ;;
			33) dd_xitong_3 && bash reinstall.sh kali && reboot && exit ;;
			34) dd_xitong_3 && bash reinstall.sh openeuler && reboot && exit ;;
			35) dd_xitong_3 && bash reinstall.sh opensuse && reboot && exit ;;
			36) dd_xitong_3 && bash reinstall.sh fnos && reboot && exit ;;
			41) dd_xitong_2 && bash InstallNET.sh -windows 11 -lang "cn" && reboot && exit ;;
			42) dd_xitong_2 && bash InstallNET.sh -windows 10 -lang "cn" && reboot && exit ;;
			43) dd_xitong_4 && bash reinstall.sh windows --iso="https://archive.org/download/en_windows_7_professional_with_sp1_x64_dvd_u_676939_201906/en_windows_7_professional_with_sp1_x64_dvd_u_676939.iso" --image-name='windows 7 professional' && reboot && exit ;;
			44) dd_xitong_2 && bash InstallNET.sh -windows 2025 -lang "cn" && reboot && exit ;;
			45) dd_xitong_2 && bash InstallNET.sh -windows 2022 -lang "cn" && reboot && exit ;;
			46) dd_xitong_2 && bash InstallNET.sh -windows 2019 -lang "cn" && reboot && exit ;;
			47) dd_xitong_4 && bash reinstall.sh dd --img https://r2.hotdog.eu.org/win11-arm-with-pagefile-15g.xz && reboot && exit ;;
			*)  break ;;
		esac
	done
}

# ======================== 4. 一条龙系统调优及子模块 ========================
tuning_run_noproxy() {
	(
		unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
		"$@"
	)
}

tuning_curl() {
	tuning_run_noproxy curl --proxy '' --noproxy '*' "$@"
}

linuxmirrors_run_script() {
	local source="$1" script result
	shift
	script="$(mktemp)" || return 1
	if ! LC_ALL=C sed 's/\[\[:ascii:\]\]/[\\ -~]/g' "$source" > "$script"; then
		rm -f -- "$script"
		return 1
	fi
	if bash "$script" "$@"; then result=0; else result=$?; fi
	rm -f -- "$script"
	return "$result"
}

linuxmirrors_run_url() {
	local url="$1" script result
	shift
	script="$(mktemp)" || return 1
	if ! curl -fsSL --max-time 60 "$url" -o "$script"; then
		rm -f -- "$script"
		return 1
	fi
	if linuxmirrors_run_script "$script" "$@"; then result=0; else result=$?; fi
	rm -f -- "$script"
	return "$result"
}

preserve_armbian_mirrors() {
	if [ -f /etc/armbian-release ] || grep -Eiq '^(ID|NAME|PRETTY_NAME)="?armbian([" ]|$)' /etc/os-release 2>/dev/null; then
		echo "检测到 Armbian 系统，保留原有软件源。"
		return 0
	fi
	return 1
}

tuning_switch_mirror() {
	preserve_armbian_mirrors && return 0
	local country
	country="$(tuning_curl --fail --silent --show-error --max-time 10 https://ipinfo.io/country 2>/dev/null | tr -d '\r\n' || true)"
	if [ "$country" = "CN" ]; then
		tuning_run_noproxy linuxmirrors_run_url https://linuxmirrors.cn/main.sh --source mirrors.huaweicloud.com --protocol https --use-intranet-source false --backup true --upgrade-software false --clean-cache false --ignore-backup-tips --install-epel false --pure-mode
	elif grep -qi oracle /etc/os-release 2>/dev/null; then
		tuning_run_noproxy linuxmirrors_run_url https://linuxmirrors.cn/main.sh --source mirrors.xtom.com --protocol https --use-intranet-source false --backup true --upgrade-software false --clean-cache false --ignore-backup-tips --install-epel false --pure-mode
	else
		tuning_run_noproxy linuxmirrors_run_url https://linuxmirrors.cn/main.sh --use-official-source true --protocol https --use-intranet-source false --backup true --upgrade-software false --clean-cache false --ignore-backup-tips --install-epel false --pure-mode
	fi
}

calc_swap_mb() {
	local mem_mb swap_mb
	mem_mb=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
	[[ "$mem_mb" =~ ^[0-9]+$ ]] && [ "$mem_mb" -gt 0 ] || mem_mb=2048
	swap_mb=$((mem_mb / 2))
	[ "$swap_mb" -lt 1024 ] && swap_mb=1024
	echo "$swap_mb"
}

add_swap() {
	local new_swap="$1"
	local swap_partitions
	swap_partitions=$(grep -E '^/dev/' /proc/swaps 2>/dev/null | awk '{print $1}')

	for partition in $swap_partitions; do
		swapoff "$partition" 2>/dev/null || true
		wipefs -a "$partition" 2>/dev/null || true
		mkswap -f "$partition" 2>/dev/null || true
	done

	swapoff /swapfile 2>/dev/null || true
	rm -f /swapfile

	local swap_ok=0
	if fallocate -l "${new_swap}M" /swapfile 2>/dev/null; then
		chmod 600 /swapfile
		if mkswap /swapfile >/dev/null 2>&1 && swapon /swapfile 2>/dev/null; then
			swap_ok=1
		fi
	fi

	if [ "$swap_ok" -eq 0 ]; then
		rm -f /swapfile
		dd if=/dev/zero of=/swapfile bs=1M count="$new_swap" status=none || return 1
		chmod 600 /swapfile
		mkswap /swapfile || return 1
		swapon /swapfile || return 1
	fi

	sed -i '/\/swapfile/d' /etc/fstab
	echo "/swapfile swap swap defaults 0 0" >> /etc/fstab

	if [ -f /etc/alpine-release ]; then
		echo "nohup swapon /swapfile" > /etc/local.d/swap.start
		chmod +x /etc/local.d/swap.start
		rc-update add local 2>/dev/null || true
	fi

	echo -e "虚拟内存大小已调整为 ${gl_huang}${new_swap}${gl_bai}M"
}

ip6tables_available() {
	command -v ip6tables >/dev/null 2>&1 && ip6tables -L >/dev/null 2>&1
}

ensure_crontab() {
	if command -v crontab >/dev/null 2>&1; then
		return 0
	fi
	if command -v apt >/dev/null 2>&1; then
		install cron
	elif command -v dnf >/dev/null 2>&1 || command -v yum >/dev/null 2>&1; then
		install cronie
	elif command -v apk >/dev/null 2>&1; then
		install dcron
	elif command -v pacman >/dev/null 2>&1; then
		install cronie
	fi
}

save_iptables_rules() {
	mkdir -p /etc/iptables
	local rules_temp rules6_temp=""
	rules_temp=$(mktemp /etc/iptables/.rules.v4.XXXXXX) || return 1
	ip6tables_available && rules6_temp=$(mktemp /etc/iptables/.rules.v6.XXXXXX)

	if ! iptables-save > "$rules_temp" || ! mv -f -- "$rules_temp" /etc/iptables/rules.v4; then
		rm -f -- "$rules_temp" "$rules6_temp"
		return 1
	fi
	if [ -n "$rules6_temp" ]; then
		if ! ip6tables-save > "$rules6_temp" || ! mv -f -- "$rules6_temp" /etc/iptables/rules.v6; then
			rm -f -- "$rules6_temp"
			return 1
		fi
	fi

	if ensure_crontab; then
		local cur_cron
		cur_cron=$(crontab -l 2>/dev/null | grep -v 'iptables-restore' | grep -v 'ip6tables-restore' || true)
		{
			[ -n "$cur_cron" ] && echo "$cur_cron"
			echo '@reboot iptables-restore < /etc/iptables/rules.v4'
			[ -n "$rules6_temp" ] && echo '@reboot ip6tables-restore < /etc/iptables/rules.v6'
		} | crontab - >/dev/null 2>&1 || true
	fi
}

open_port() {
	local port="$1"
	install iptables || return 1
	iptables -D INPUT -p tcp --dport "$port" -j DROP 2>/dev/null || true
	iptables -D INPUT -p udp --dport "$port" -j DROP 2>/dev/null || true
	iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport "$port" -j ACCEPT || return 1
	iptables -C INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p udp --dport "$port" -j ACCEPT || return 1

	if ip6tables_available; then
		ip6tables -D INPUT -p tcp --dport "$port" -j DROP 2>/dev/null || true
		ip6tables -D INPUT -p udp --dport "$port" -j DROP 2>/dev/null || true
		ip6tables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null || ip6tables -I INPUT 1 -p tcp --dport "$port" -j ACCEPT || return 1
		ip6tables -C INPUT -p udp --dport "$port" -j ACCEPT 2>/dev/null || ip6tables -I INPUT 1 -p udp --dport "$port" -j ACCEPT || return 1
	fi
	save_iptables_rules || true
}

iptables_open_all() {
	install iptables || return 1
	local docker_was_active=0
	if command -v docker >/dev/null 2>&1; then
		if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
			systemctl is-active --quiet docker 2>/dev/null && docker_was_active=1
		else
			pgrep -x dockerd >/dev/null 2>&1 && docker_was_active=1
		fi
	fi

	iptables -P INPUT ACCEPT || return 1
	iptables -P FORWARD ACCEPT || return 1
	iptables -P OUTPUT ACCEPT || return 1
	iptables -F INPUT || return 1
	iptables -F OUTPUT || return 1
	[ "$docker_was_active" -eq 0 ] && iptables -F FORWARD || true

	if ip6tables_available; then
		ip6tables -P INPUT ACCEPT || return 1
		ip6tables -P FORWARD ACCEPT || return 1
		ip6tables -P OUTPUT ACCEPT || return 1
		ip6tables -F INPUT || return 1
		ip6tables -F OUTPUT || return 1
		[ "$docker_was_active" -eq 0 ] && ip6tables -F FORWARD || true
	fi

	# 若 fail2ban 正在运行，重载以恢复其防护链
	if command -v fail2ban-client >/dev/null 2>&1 && fail2ban-client ping >/dev/null 2>&1; then
		fail2ban-client reload >/dev/null 2>&1 || true
	fi

	save_iptables_rules || true
}

new_ssh_port() {
	local new_port="$1" config="/etc/ssh/sshd_config" mode="service" attempt listeners
	[[ "$new_port" =~ ^[0-9]{1,5}$ ]] && [ "$new_port" -ge 1 ] && [ "$new_port" -le 65535 ] || return 1
	new_port=$((10#$new_port))
	command -v ss >/dev/null 2>&1 || { echo "检查 SSH 监听需要 ss（iproute2）。"; return 1; }
	[ -f "$config" ] && [ ! -L "$config" ] || return 1

	listeners=$(ss -H -ltnp "sport = :$new_port") || return 1
	if [ -n "$listeners" ] && ! grep -F '"sshd"' <<<"$listeners" >/dev/null; then
		echo "错误: TCP 端口 $new_port 已被占用，未修改 SSH 配置。"
		return 1
	fi

	[ ! -d /run/sshd ] && mkdir -p -m 0755 /run/sshd
	sshd -t || return 1

	if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet ssh.socket 2>/dev/null; then
		mode="socket"
	fi

	cp -p "$config" "$config.bak" || return 1
	if ! sed -i -e "1i Port $new_port" -e '/^[[:space:]]*[Pp][Oo][Rr][Tt][[:space:]=]/d' "$config" ||
		! grep -Fxq "Port $new_port" "$config" ||
		! sshd -t || ! open_port "$new_port"; then
		cp -p "$config.bak" "$config" || echo "错误: SSH 配置恢复失败，请检查 $config.bak"
		return 1
	fi

	if restart_ssh; then
		local listen_re='"sshd"'
		[ "$mode" = "socket" ] && listen_re='"(sshd|systemd)"'
		for attempt in {1..10}; do
			if ss -H -ltnp "sport = :$new_port" 2>/dev/null | grep -Eq "$listen_re"; then
				echo -e "SSH 端口已修改为: ${gl_huang}${new_port}${gl_bai}"
				echo "请保留当前连接，确认安全组和防火墙放行后，用新会话测试登录。"
				return 0
			fi
			sleep 0.2
		done
	fi

	echo "错误: SSH 新端口未进入监听状态，正在恢复原配置。"
	cp -p "$config.bak" "$config" && restart_ssh || echo "错误: SSH 恢复失败，请保持当前会话并检查 $config.bak"
	return 1
}

f2b_install_sshd() {
	if command -v apt &>/dev/null; then
		install rsyslog || return 1
		systemctl enable --now rsyslog.service || return 1
		if [ ! -e /var/log/auth.log ]; then
			touch /var/log/auth.log && chmod 0640 /var/log/auth.log
		fi
	fi

	install fail2ban || return 1

	if command -v dnf &>/dev/null || command -v yum &>/dev/null; then
		install rsyslog || return 1
		systemctl enable --now rsyslog.service || return 1
		if [ ! -e /var/log/secure ]; then
			touch /var/log/secure && chmod 0600 /var/log/secure
			command -v restorecon >/dev/null 2>&1 && restorecon /var/log/secure || true
		fi
	fi

	# 同步当前 SSH 端口与日志路径到 fail2ban（防止修改端口为 5522 后仍只监控 22）
	local cur_ssh_port
	cur_ssh_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
	[[ "$cur_ssh_port" =~ ^[0-9]+$ ]] || cur_ssh_port=22
	mkdir -p /etc/fail2ban/jail.d
	if command -v dnf &>/dev/null || command -v yum &>/dev/null; then
		cat > /etc/fail2ban/jail.d/shanvps-sshd.local <<EOF
[sshd]
enabled = true
port = ${cur_ssh_port}
logpath = /var/log/secure
backend = %(sshd_backend)s
EOF
	else
		cat > /etc/fail2ban/jail.d/shanvps-sshd.local <<EOF
[sshd]
enabled = true
port = ${cur_ssh_port}
EOF
	fi

	if command -v apk >/dev/null 2>&1; then
		rc-update add fail2ban default || return 1
		rc-service fail2ban start || return 1
	else
		systemctl enable --now fail2ban.service || return 1
	fi

	fail2ban-client -t >/dev/null 2>&1 || return 1
	if ! fail2ban-client reload >/dev/null 2>&1; then
		if command -v apk >/dev/null 2>&1; then
			rc-service fail2ban restart || return 1
		else
			systemctl restart fail2ban.service || return 1
		fi
	fi
	sleep 2
	fail2ban-client status || true
}

bbr_on() {
	local conf="/etc/sysctl.d/99-shanvps-optimize.conf"
	mkdir -p /etc/sysctl.d
	rm -f /etc/sysctl.d/99-bbr.conf 2>/dev/null || true
	modprobe tcp_bbr 2>/dev/null || true
	if [ ! -f "$conf" ]; then
		cat > "$conf" <<'EOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF
	fi
	sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf 2>/dev/null || true
	sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf 2>/dev/null || true
	sysctl -p "$conf" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
}

auto_optimize_dns() {
	if ! command -v chattr >/dev/null 2>&1; then
		install e2fsprogs || true
	fi
	ip_address
	local country="${ip_country:-}" dns1_ipv4 dns2_ipv4 dns1_ipv6 dns2_ipv6
	[ -z "$country" ] && country=$(curl -fsSL --max-time 5 https://ipinfo.io/country 2>/dev/null | tr -d '\r\n' || true)
	if [ "$country" = "CN" ]; then
		dns1_ipv4="223.5.5.5"
		dns2_ipv4="183.60.83.19"
		dns1_ipv6="2400:3200::1"
		dns2_ipv6="2400:da00::6666"
	else
		dns1_ipv4="1.1.1.1"
		dns2_ipv4="8.8.8.8"
		dns1_ipv6="2606:4700:4700::1111"
		dns2_ipv6="2001:4860:4860::8888"
	fi

	chattr -i /etc/resolv.conf 2>/dev/null || true
	# 若 /etc/resolv.conf 是指向 systemd-resolved 等服务的软链接，先移除软链接再创建独立文件
	if [ -L /etc/resolv.conf ]; then
		rm -f /etc/resolv.conf
	fi
	: > /etc/resolv.conf
	if [ -n "$ipv4_address" ]; then
		echo "nameserver $dns1_ipv4" >> /etc/resolv.conf
		echo "nameserver $dns2_ipv4" >> /etc/resolv.conf
	fi
	if [ -n "$ipv6_address" ]; then
		echo "nameserver $dns1_ipv6" >> /etc/resolv.conf
		echo "nameserver $dns2_ipv6" >> /etc/resolv.conf
	fi
	if [ ! -s /etc/resolv.conf ]; then
		echo "nameserver 223.5.5.5" >> /etc/resolv.conf
		echo "nameserver 8.8.8.8" >> /etc/resolv.conf
	fi
	chattr +i /etc/resolv.conf 2>/dev/null || true
}

prefer_ipv4() {
	grep -q '^precedence ::ffff:0:0/96  100' /etc/gai.conf 2>/dev/null \
		|| echo 'precedence ::ffff:0:0/96  100' >> /etc/gai.conf
	echo "已切换为 IPv4 优先"
}

install_docker() {
	if command -v docker &>/dev/null; then
		return 0
	fi
	echo -e "${gl_kjlan}正在安装 Docker 环境...${gl_bai}"
	if command -v apt &>/dev/null || command -v yum &>/dev/null || command -v dnf &>/dev/null; then
		local country
		country=$(curl -s --max-time 5 https://ipinfo.io/country 2>/dev/null | tr -d '\r\n' || true)
		if [ "$country" = "CN" ]; then
			linuxmirrors_run_url https://linuxmirrors.cn/docker.sh \
				--source mirrors.huaweicloud.com/docker-ce \
				--source-registry docker.1ms.run \
				--protocol https \
				--use-intranet-source false \
				--install-latest true \
				--close-firewall false \
				--ignore-backup-tips
		else
			linuxmirrors_run_url https://linuxmirrors.cn/docker.sh \
				--source download.docker.com \
				--source-registry registry.hub.docker.com \
				--protocol https \
				--use-intranet-source false \
				--install-latest true \
				--close-firewall false \
				--ignore-backup-tips
		fi
	else
		install docker docker-compose
	fi
}

tuning_kernel_auto() {
	local conf="/etc/sysctl.d/99-shanvps-optimize.conf"
	mkdir -p /etc/sysctl.d /etc/modules-load.d || return 1
	[ -f "$conf" ] && cp "$conf" "${conf}.bak.$(date +%s)"

	local mem_mb iface speed=0 target_cc="cubic" qdisc="fq_codel"
	mem_mb=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
	[[ "$mem_mb" =~ ^[0-9]+$ ]] && [ "$mem_mb" -gt 0 ] || mem_mb=1024

	iface=$(ip route show default 2>/dev/null | awk '/default/{print $5; exit}')
	[ -z "$iface" ] && iface=$(ls /sys/class/net/ 2>/dev/null | grep -v '^lo$' | head -1)
	if [ -n "$iface" ] && [ -r "/sys/class/net/${iface}/speed" ]; then
		speed=$(cat "/sys/class/net/${iface}/speed" 2>/dev/null || echo 0)
	fi
	[[ "$speed" =~ ^[0-9]+$ ]] && [ "$speed" -gt 0 ] || speed=1000

	local tcp_rmem_max tcp_wmem_max tcp_rmem tcp_wmem somaxconn netdev_backlog netdev_budget
	if [ "$speed" -lt 100 ]; then
		tcp_rmem="4096 65536 2097152"; tcp_wmem="4096 65536 2097152"
		tcp_rmem_max=2097152; tcp_wmem_max=2097152
		somaxconn=1024; netdev_backlog=1000; netdev_budget=300
	elif [ "$speed" -lt 1000 ]; then
		tcp_rmem="4096 131072 16777216"; tcp_wmem="4096 131072 16777216"
		tcp_rmem_max=16777216; tcp_wmem_max=16777216
		somaxconn=4096; netdev_backlog=5000; netdev_budget=600
	elif [ "$speed" -lt 10000 ]; then
		tcp_rmem="4096 262144 67108864"; tcp_wmem="4096 262144 67108864"
		tcp_rmem_max=67108864; tcp_wmem_max=67108864
		somaxconn=8192; netdev_backlog=10000; netdev_budget=1200
	else
		tcp_rmem="4096 524288 134217728"; tcp_wmem="4096 524288 134217728"
		tcp_rmem_max=134217728; tcp_wmem_max=134217728
		somaxconn=16384; netdev_backlog=20000; netdev_budget=2400
	fi

	if [ "$mem_mb" -lt 512 ]; then
		tcp_rmem="4096 32768 1048576"; tcp_wmem="4096 32768 1048576"
		tcp_rmem_max=1048576; tcp_wmem_max=1048576
	fi

	local swappiness min_free_kb
	if [ "$mem_mb" -ge 16384 ]; then
		swappiness=5; min_free_kb=131072
	elif [ "$mem_mb" -ge 4096 ]; then
		swappiness=10; min_free_kb=65536
	elif [ "$mem_mb" -ge 1024 ]; then
		swappiness=20; min_free_kb=32768
	else
		swappiness=30; min_free_kb=16384
	fi

	modprobe tcp_bbr 2>/dev/null || true
	if sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -qw bbr; then
		target_cc="bbr"
		qdisc="fq"
	fi

	cat > "$conf" <<EOF
# shanvps 自动内核与网络优化配置
# 内存: ${mem_mb}MB | 网卡速率: ${speed}Mbps | 拥塞算法: ${target_cc}

net.core.default_qdisc = ${qdisc}
net.ipv4.tcp_congestion_control = ${target_cc}

net.core.rmem_max = ${tcp_rmem_max}
net.core.wmem_max = ${tcp_wmem_max}
net.ipv4.tcp_rmem = ${tcp_rmem}
net.ipv4.tcp_wmem = ${tcp_wmem}
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192

net.core.somaxconn = ${somaxconn}
net.core.netdev_max_backlog = ${netdev_backlog}
net.core.netdev_budget = ${netdev_budget}

net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_max_syn_backlog = ${somaxconn}
net.ipv4.tcp_max_tw_buckets = 65536
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_syn_retries = 3
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.ip_local_port_range = 1024 65535
net.ipv4.tcp_max_orphans = 32768

net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.default.rp_filter = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

vm.swappiness = ${swappiness}
vm.dirty_ratio = 15
vm.dirty_background_ratio = 5
vm.overcommit_memory = 1
vm.min_free_kbytes = ${min_free_kb}
vm.vfs_cache_pressure = 50

fs.file-max = 1048576
fs.nr_open = 1048576
EOF

	rm -f /etc/sysctl.d/99-bbr.conf 2>/dev/null || true
	sysctl -p "$conf" >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || true
	echo -e "内核参数优化已写入 ${gl_huang}${conf}${gl_bai}（内存 ${mem_mb}MB，算法 ${target_cc}/${qdisc}）"
}

run_tuning_step() {
	local idx="$1" label="$2"
	shift 2
	echo "------------------------------------------------"
	echo -e "${gl_kjlan}[${idx}/11] ${label}...${gl_bai}"
	if "$@"; then
		echo -e "[${gl_lv}OK${gl_bai}] ${idx}/11. ${label}"
		return 0
	else
		echo -e "[${gl_hong}FAIL${gl_bai}] ${idx}/11. ${label}，一键调优已停止"
		return 1
	fi
}

one_click_tuning() {
	root_use || return 1
	local target_swap_mb cur_ssh_port target_ssh_port
	target_swap_mb=$(calc_swap_mb)
	cur_ssh_port=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
	[[ "$cur_ssh_port" =~ ^[0-9]+$ ]] || cur_ssh_port=22

	clear
	echo "一键系统调优"
	echo "------------------------------------------------"
	echo "将对以下内容进行操作与优化："
	echo "1. 优化系统更新源，更新系统到最新"
	echo "2. 清理系统垃圾文件"
	echo -e "3. 设置虚拟内存为 ${gl_huang}${target_swap_mb}M${gl_bai}（物理内存一半，最小 1G）"
	echo -e "4. 配置 SSH 端口（当前: ${gl_huang}${cur_ssh_port}${gl_bai}，可自定义或保持不变）"
	echo -e "5. 启动 fail2ban 防御 SSH 暴力破解"
	echo -e "6. 开放入站端口（保留已有 Docker 转发链）"
	echo -e "7. 设置时区到 ${gl_huang}Asia/Shanghai${gl_bai}"
	echo -e "8. 自动优化 DNS 地址（${gl_huang}海外: 1.1.1.1/8.8.8.8  国内: 223.5.5.5${gl_bai}）"
	echo -e "9. 设置网络为 ${gl_huang}IPv4 优先${gl_bai}"
	echo -e "10. 安装基础工具（${gl_huang}docker wget sudo tar unzip socat btop htop vim${gl_bai}）"
	echo -e "11. 开启 ${gl_huang}BBR${gl_bai} 与 Linux 内核网络参数自适应调优"
	echo "------------------------------------------------"
	read -e -p "确定开始一键调优吗？(Y/N): " choice

	case "$choice" in
		[Yy])
			read -e -p "请输入要设置的 SSH 端口（回车默认 5522，输入 0 保持当前端口 ${cur_ssh_port}）: " target_ssh_port
			if [ -z "$target_ssh_port" ]; then
				target_ssh_port=5522
			elif [ "$target_ssh_port" = "0" ]; then
				target_ssh_port=$((10#$cur_ssh_port))
			elif [[ "$target_ssh_port" =~ ^[0-9]{1,5}$ ]] && [ "$((10#$target_ssh_port))" -ge 1 ] && [ "$((10#$target_ssh_port))" -le 65535 ]; then
				target_ssh_port=$((10#$target_ssh_port))
			else
				echo -e "${gl_hong}错误: SSH 端口无效${gl_bai}"
				return 1
			fi

			clear
			echo "------------------------------------------------"
			echo -e "${gl_kjlan}[1/11] 优化软件源并更新系统...${gl_bai}"
			tuning_switch_mirror || echo -e "${gl_huang}提示: 换源未完成，继续执行系统更新${gl_bai}"
			if tuning_run_noproxy linux_update; then
				echo -e "[${gl_lv}OK${gl_bai}] 1/11. 优化软件源并更新系统"
			else
				echo -e "[${gl_hong}FAIL${gl_bai}] 1/11. 更新系统失败，一键调优已停止"
				return 1
			fi

			run_tuning_step 2 "清理系统垃圾文件" linux_clean || return 1
			run_tuning_step 3 "设置虚拟内存 ${target_swap_mb}M（内存一半，最小 1G）" add_swap "$target_swap_mb" || return 1

			if [ "$target_ssh_port" = "$cur_ssh_port" ]; then
				echo "------------------------------------------------"
				echo -e "[${gl_lv}OK${gl_bai}] 4/11. 保持当前 SSH 端口 ${cur_ssh_port}"
			else
				run_tuning_step 4 "设置 SSH 端口号为 ${target_ssh_port}" new_ssh_port "$target_ssh_port" || return 1
			fi

			run_tuning_step 5 "启动 fail2ban 防御 SSH 暴力破解" f2b_install_sshd || return 1
			run_tuning_step 6 "开放入站端口" iptables_open_all || return 1
			run_tuning_step 7 "设置时区到 Asia/Shanghai" set_timedate Asia/Shanghai || return 1
			run_tuning_step 8 "自动优化 DNS 地址" auto_optimize_dns || return 1
			run_tuning_step 9 "设置网络为 IPv4 优先" prefer_ipv4 || return 1

			echo "------------------------------------------------"
			echo -e "${gl_kjlan}[10/11] 安装基础工具...${gl_bai}"
			local tool missing_tools=()
			install_docker || true
			for tool in wget sudo tar unzip socat btop htop vim; do
				install "$tool" || true
			done
			for tool in docker wget sudo tar unzip socat btop htop vim; do
				command -v "$tool" >/dev/null 2>&1 || missing_tools+=("$tool")
			done
			if [ "${#missing_tools[@]}" -gt 0 ]; then
				echo -e "[${gl_huang}WARN${gl_bai}] 10/11. 以下工具未安装成功: ${missing_tools[*]}，继续调优"
			else
				echo -e "[${gl_lv}OK${gl_bai}] 10/11. 安装基础工具"
			fi

			run_tuning_step 11 "开启 BBR 与内核网络参数优化" tuning_kernel_auto || return 1
			echo "------------------------------------------------"
			echo -e "${gl_lv}一键系统调优已完成！${gl_bai}"
			;;
		[Nn])
			echo "已取消"
			;;
		*)
			echo "无效的选择，请输入 Y 或 N。"
			;;
	esac
}

# ======================== 5. 修改主机名 ========================
change_hostname() {
	root_use || return 1
	while true; do
		clear
		local current_hostname new_hostname
		current_hostname=$(uname -n)
		echo -e "当前主机名: ${gl_huang}${current_hostname}${gl_bai}"
		echo "------------------------"
		read -e -p "请输入新的主机名（输入 0 退出）: " new_hostname
		if [ -n "$new_hostname" ] && [ "$new_hostname" != "0" ]; then
			if [[ ! "$new_hostname" =~ ^[a-zA-Z0-9]([a-zA-Z0-9.-]{0,61}[a-zA-Z0-9])?$ ]]; then
				echo -e "${gl_hong}错误: 主机名仅支持字母、数字、连字符(-)和点(.)，且不能以连字符或点开头/结尾。${gl_bai}"
				break_end 1
				continue
			fi
			if [ -f /etc/alpine-release ]; then
				echo "$new_hostname" > /etc/hostname
				hostname "$new_hostname"
			else
				hostnamectl set-hostname "$new_hostname" 2>/dev/null || hostname "$new_hostname"
				echo "$new_hostname" > /etc/hostname
				systemctl restart systemd-hostnamed 2>/dev/null || true
			fi

			if grep -Eq '^127\.0\.0\.1[[:space:]]' /etc/hosts; then
				sed -i "s/^127\.0\.0\.1[[:space:]].*/127.0.0.1       ${new_hostname} localhost localhost.localdomain/" /etc/hosts
			else
				echo "127.0.0.1       ${new_hostname} localhost localhost.localdomain" >> /etc/hosts
			fi

			if grep -Eq '^::1[[:space:]]' /etc/hosts; then
				sed -i "s/^::1[[:space:]].*/::1             ${new_hostname} localhost localhost.localdomain ipv6-localhost ipv6-loopback/" /etc/hosts
			else
				echo "::1             ${new_hostname} localhost localhost.localdomain ipv6-localhost ipv6-loopback" >> /etc/hosts
			fi

			echo -e "${gl_lv}主机名已更改为: ${new_hostname}${gl_bai}"
			break_end 0
		else
			break
		fi
	done
}

# ======================== 6. 命令行美化 ========================
shell_bianse_profile() {
	local bianse="$1"
	if [ -f /etc/alpine-release ] && [ ! -f "${HOME}/.local/share/blesh/ble.sh" ]; then
		touch ~/.profile
		sed -i '/^PS1=/d' ~/.profile
		[ -n "$bianse" ] && echo "${bianse}" >> ~/.profile
	else
		touch ~/.bashrc
		sed -i '/^PS1=/d' ~/.bashrc
		[ -f ~/.profile ] && sed -i '/^PS1=/d' ~/.profile
		if [ -n "$bianse" ]; then
			# 若已启用 ble.sh，则把 PS1 放在 ble-attach 之前以保持整洁
			if grep -q '# >>> shanvps blesh-tail >>>' ~/.bashrc 2>/dev/null; then
				local tmp_rc
				tmp_rc=$(mktemp) || return 1
				PS1_LINE="$bianse" awk '
					/# >>> shanvps blesh-tail >>>/ { print ENVIRON["PS1_LINE"] }
					{ print }
				' ~/.bashrc > "$tmp_rc" && mv -f "$tmp_rc" ~/.bashrc
			else
				echo "${bianse}" >> ~/.bashrc
			fi
		fi
	fi
	echo -e "${gl_lv}变更完成。重新连接 SSH 后可查看变化！${gl_bai}"
	hash -r
	break_end 0
}

strip_shanvps_blesh_blocks() {
	local rc_file="${HOME}/.bashrc"
	[ -f "$rc_file" ] || return 0
	local tmp_rc
	tmp_rc=$(mktemp) || return 1
	awk '
		/# >>> shanvps blesh-head >>>/ { skip=1; next }
		/# <<< shanvps blesh-head <<</ { skip=0; next }
		/# >>> shanvps blesh-tail >>>/ { skip=1; next }
		/# <<< shanvps blesh-tail <<</ { skip=0; next }
		!skip { print }
	' "$rc_file" > "$tmp_rc" && mv -f "$tmp_rc" "$rc_file"
}

install_shell_enhance() {
	root_use || return 1
	echo -e "${gl_kjlan}正在安装智能补全与语法高亮（ble.sh + bash-completion + fzf）...${gl_bai}"

	# 1. 安装系统依赖
	install curl tar gawk || return 1
	if command -v apt >/dev/null 2>&1; then
		install xz-utils bash-completion fzf || return 1
	else
		install xz bash-completion fzf || return 1
	fi
	if [ -f /etc/alpine-release ]; then
		install bash || return 1
	fi

	# 2. 下载并安装 ble.sh 预编译包
	local tmp_dir ble_url extracted_dir
	tmp_dir=$(mktemp -d /tmp/shanvps-blesh.XXXXXX) || return 1
	ble_url="${gh_proxy}github.com/akinomyoga/ble.sh/releases/download/nightly/ble-nightly.tar.xz"

	echo -e "${gl_kjlan}正在下载 ble.sh 预编译包...${gl_bai}"
	if ! curl -fsSL --connect-timeout 15 --max-time 120 "$ble_url" -o "${tmp_dir}/ble-nightly.tar.xz"; then
		echo -e "${gl_hong}错误: ble.sh 下载失败，国内机器可设置 GH_PROXY 环境变量后重试${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi

	if ! tar -xJf "${tmp_dir}/ble-nightly.tar.xz" -C "$tmp_dir"; then
		echo -e "${gl_hong}错误: ble.sh 解压失败${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi

	extracted_dir=$(find "$tmp_dir" -maxdepth 1 -mindepth 1 -type d -name 'ble-*' | head -n 1)
	if [ -z "$extracted_dir" ] || [ ! -f "${extracted_dir}/ble.sh" ]; then
		echo -e "${gl_hong}错误: 未找到 ble.sh 安装文件${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi

	mkdir -p "${HOME}/.local/share"
	bash "${extracted_dir}/ble.sh" --install "${HOME}/.local/share" || {
		echo -e "${gl_hong}错误: ble.sh 安装失败${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	}
	rm -rf -- "$tmp_dir"

	# 3. 写入精简版 ~/.blerc（类 Warp 体验配置）
	cat > "${HOME}/.blerc" <<'EOF'
# shanvps blerc
bleopt complete_auto_complete=1
bleopt complete_auto_delay=100
bleopt complete_menu_style=align-nowrap
bleopt highlight_syntax=1
bleopt prompt_eol_mark=''
EOF

	# 4. 注入 ~/.bashrc（头尾标记块，支持无痕卸载）
	touch "${HOME}/.bashrc"
	strip_shanvps_blesh_blocks || return 1

	local tmp_rc
	tmp_rc=$(mktemp) || return 1
	{
		cat <<'EOF'
# >>> shanvps blesh-head >>>
[[ $- == *i* ]] && [ -f "${HOME}/.local/share/blesh/ble.sh" ] && source "${HOME}/.local/share/blesh/ble.sh" --noattach
# <<< shanvps blesh-head <<<
EOF
		cat "${HOME}/.bashrc"
		cat <<'EOF'
# >>> shanvps blesh-tail >>>
if [[ $- == *i* ]]; then
	[ -f /usr/share/bash-completion/bash_completion ] && source /usr/share/bash-completion/bash_completion
	if command -v fzf >/dev/null 2>&1; then
		if fzf --bash >/dev/null 2>&1; then
			eval "$(fzf --bash)"
		else
			for _fzf_script in \
				/usr/share/doc/fzf/examples/key-bindings.bash \
				/usr/share/doc/fzf/examples/completion.bash \
				/usr/share/fzf/key-bindings.bash \
				/usr/share/fzf/completion.bash; do
				[ -f "$_fzf_script" ] && source "$_fzf_script"
			done
			unset _fzf_script
		fi
	fi
	[[ ! ${BLE_VERSION-} ]] || ble-attach
fi
# <<< shanvps blesh-tail <<<
EOF
	} > "$tmp_rc" && mv -f "$tmp_rc" "${HOME}/.bashrc"

	echo -e "${gl_lv}智能补全与语法高亮已安装完成！${gl_bai}"
	echo -e "快捷键说明："
	echo -e "  ${gl_huang}→ / End${gl_bai}   采纳右侧灰色历史预测命令"
	echo -e "  ${gl_huang}Tab${gl_bai}       打开交互式补全菜单（方向键选择）"
	echo -e "  ${gl_huang}Ctrl+R${gl_bai}    fzf 模糊搜索历史命令"
	echo -e "  ${gl_huang}Ctrl+T${gl_bai}    fzf 模糊搜索文件"
	if [ -f /etc/alpine-release ]; then
		echo -e "${gl_huang}提示: Alpine 默认 Shell 为 ash，请执行 bash 进入增强环境。${gl_bai}"
	else
		echo -e "${gl_huang}提示: 重新连接 SSH 或执行 exec bash 立即生效。${gl_bai}"
	fi
}

uninstall_shell_enhance() {
	strip_shanvps_blesh_blocks
	rm -rf "${HOME}/.local/share/blesh"
	if [ -f "${HOME}/.blerc" ] && grep -q '^# shanvps blerc' "${HOME}/.blerc" 2>/dev/null; then
		rm -f "${HOME}/.blerc"
	fi
	echo -e "${gl_lv}已卸载 ble.sh 与 ~/.bashrc 注入配置，重新连接 SSH 或执行 exec bash 生效。${gl_bai}"
}

shell_bianse() {
	while true; do
		clear
		local enhance_status="${gl_hui}[未启用]${gl_bai}"
		if [ -f "${HOME}/.local/share/blesh/ble.sh" ] && grep -q '# >>> shanvps blesh-head >>>' "${HOME}/.bashrc" 2>/dev/null; then
			enhance_status="${gl_lv}[已启用]${gl_bai}"
		fi

		echo "命令行美化工具"
		echo "------------------------"
		echo -e "1. \033[1;32mroot \033[1;34mlocalhost \033[1;31m~ \033[0m${gl_bai}#"
		echo -e "2. \033[1;35mroot \033[1;36mlocalhost \033[1;33m~ \033[0m${gl_bai}#"
		echo -e "3. \033[1;31mroot \033[1;32mlocalhost \033[1;34m~ \033[0m${gl_bai}#"
		echo -e "4. \033[1;36mroot \033[1;33mlocalhost \033[1;37m~ \033[0m${gl_bai}#"
		echo -e "5. \033[1;37mroot \033[1;31mlocalhost \033[1;32m~ \033[0m${gl_bai}#"
		echo -e "6. \033[1;33mroot \033[1;34mlocalhost \033[1;35m~ \033[0m${gl_bai}#"
		echo -e "7. root localhost ~ #（恢复默认配色）"
		echo "------------------------"
		echo -e "8. 开启智能补全与语法高亮（ble.sh + fzf） ${enhance_status}"
		echo -e "9. 卸载智能补全并还原配置"
		echo "------------------------"
		echo "0. 返回主菜单"
		echo "------------------------"
		read -e -p "输入你的选择: " choice

		case "$choice" in
			1) shell_bianse_profile "PS1='\[\033[1;32m\]\u\[\033[0m\]@\[\033[1;34m\]\h\[\033[0m\] \[\033[1;31m\]\w\[\033[0m\] # '" ;;
			2) shell_bianse_profile "PS1='\[\033[1;35m\]\u\[\033[0m\]@\[\033[1;36m\]\h\[\033[0m\] \[\033[1;33m\]\w\[\033[0m\] # '" ;;
			3) shell_bianse_profile "PS1='\[\033[1;31m\]\u\[\033[0m\]@\[\033[1;32m\]\h\[\033[0m\] \[\033[1;34m\]\w\[\033[0m\] # '" ;;
			4) shell_bianse_profile "PS1='\[\033[1;36m\]\u\[\033[0m\]@\[\033[1;33m\]\h\[\033[0m\] \[\033[1;37m\]\w\[\033[0m\] # '" ;;
			5) shell_bianse_profile "PS1='\[\033[1;37m\]\u\[\033[0m\]@\[\033[1;31m\]\h\[\033[0m\] \[\033[1;32m\]\w\[\033[0m\] # '" ;;
			6) shell_bianse_profile "PS1='\[\033[1;33m\]\u\[\033[0m\]@\[\033[1;34m\]\h\[\033[0m\] \[\033[1;35m\]\w\[\033[0m\] # '" ;;
			7) shell_bianse_profile "" ;;
			8) install_shell_enhance; break_end $? ;;
			9) uninstall_shell_enhance; break_end $? ;;
			*) break ;;
		esac
	done
}

# ======================== 7. 用户密钥登录模式 ========================
is_valid_ssh_pubkey() {
	[[ "$1" =~ ^(ssh-(rsa|ed25519|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)[[:space:]]+[A-Za-z0-9+/=]+ ]]
}

set_sshd_option() {
	local key="$1" value="$2" config="/etc/ssh/sshd_config"
	if grep -Eq "^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+" "$config"; then
		sed -i -E "s/^[[:space:]]*#?[[:space:]]*${key}[[:space:]]+.*/${key} ${value}/" "$config"
	else
		echo "${key} ${value}" >> "$config"
	fi
}

sshkey_on() {
	local config="/etc/ssh/sshd_config"
	if [ ! -s "${HOME}/.ssh/authorized_keys" ]; then
		echo -e "${gl_hong}错误: ${HOME}/.ssh/authorized_keys 为空，为防止锁死 SSH，已中止关闭密码登录！${gl_bai}"
		return 1
	fi

	cp -p "$config" "${config}.keybak" || return 1
	set_sshd_option "PermitRootLogin" "prohibit-password"
	set_sshd_option "PasswordAuthentication" "no"
	set_sshd_option "PubkeyAuthentication" "yes"
	if sshd -T 2>/dev/null | grep -qi '^kbdinteractiveauthentication'; then
		set_sshd_option "KbdInteractiveAuthentication" "no"
	else
		set_sshd_option "ChallengeResponseAuthentication" "no"
	fi
	rm -rf /etc/ssh/sshd_config.d/*

	if ! sshd -t 2>/dev/null; then
		echo -e "${gl_hong}错误: sshd 配置校验失败，正在恢复原配置！${gl_bai}"
		cp -p "${config}.keybak" "$config"
		return 1
	fi

	restart_ssh
	echo -e "${gl_lv}用户密钥登录模式已开启，已关闭密码登录模式，重连将会生效${gl_bai}"
}

add_sshkey() {
	chmod 700 "${HOME}"
	mkdir -p "${HOME}/.ssh"
	chmod 700 "${HOME}/.ssh"
	touch "${HOME}/.ssh/authorized_keys"

	if [ -f "${HOME}/.ssh/sshkey" ]; then
		local overwrite
		read -e -p "已存在 ${HOME}/.ssh/sshkey，是否覆盖重新生成？(y/N): " overwrite
		if [[ ! "$overwrite" =~ ^[Yy]$ ]]; then
			echo "已取消生成"
			return 130
		fi
		rm -f "${HOME}/.ssh/sshkey" "${HOME}/.ssh/sshkey.pub"
	fi

	ssh-keygen -t ed25519 -C "shanvps@sshkey" -f "${HOME}/.ssh/sshkey" -N "" || return 1

	cat "${HOME}/.ssh/sshkey.pub" >> "${HOME}/.ssh/authorized_keys"
	chmod 600 "${HOME}/.ssh/authorized_keys"

	ip_address
	echo -e "私钥信息已生成，务必复制保存，可保存成 ${gl_huang}${ipv4_address}_ssh.key${gl_bai} 文件，用于以后的 SSH 登录"
	echo "--------------------------------"
	cat "${HOME}/.ssh/sshkey"
	echo "--------------------------------"

	sshkey_on
}

import_sshkey() {
	local public_key="$1"
	local base_dir="${2:-$HOME}"
	local ssh_dir="${base_dir}/.ssh"
	local auth_keys="${ssh_dir}/authorized_keys"

	if [[ -z "$public_key" ]]; then
		read -e -p "请输入您的 SSH 公钥内容（通常以 'ssh-rsa' 或 'ssh-ed25519' 开头）: " public_key
	fi

	public_key="${public_key%$'\r'}"
	if [[ -z "$public_key" ]]; then
		echo -e "${gl_hong}错误：未输入公钥内容。${gl_bai}"
		return 1
	fi

	if ! is_valid_ssh_pubkey "$public_key"; then
		echo -e "${gl_hong}错误：看起来不像合法的 SSH 公钥。${gl_bai}"
		return 1
	fi

	if grep -Fxq "$public_key" "$auth_keys" 2>/dev/null; then
		echo "该公钥已存在，无需重复添加"
		return 0
	fi

	mkdir -p "$ssh_dir"
	chmod 700 "$ssh_dir"
	touch "$auth_keys"
	echo "$public_key" >> "$auth_keys"
	chmod 600 "$auth_keys"

	sshkey_on
}

fetch_remote_ssh_keys() {
	local keys_url="$1"
	local base_dir="${2:-$HOME}"
	local ssh_dir="${base_dir}/.ssh"
	local authorized_keys="${ssh_dir}/authorized_keys"
	local temp_file

	if [[ -z "${keys_url}" ]]; then
		read -e -p "请输入您的远端公钥 URL: " keys_url
	fi

	echo "正在从远程 URL 拉取 SSH 公钥: ${keys_url}"
	temp_file=$(mktemp)

	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --connect-timeout 10 "${keys_url}" -o "${temp_file}" || {
			echo -e "${gl_hong}错误：无法从 URL 下载公钥${gl_bai}" >&2
			rm -f "${temp_file}"
			return 1
		}
	elif command -v wget >/dev/null 2>&1; then
		wget -q --timeout=10 -O "${temp_file}" "${keys_url}" || {
			echo -e "${gl_hong}错误：无法从 URL 下载公钥${gl_bai}" >&2
			rm -f "${temp_file}"
			return 1
		}
	else
		echo -e "${gl_hong}错误：系统中未找到 curl 或 wget${gl_bai}" >&2
		rm -f "${temp_file}"
		return 1
	fi

	if [[ ! -s "${temp_file}" ]]; then
		echo -e "${gl_hong}错误：下载到的文件为空${gl_bai}" >&2
		rm -f "${temp_file}"
		return 1
	fi

	mkdir -p "${ssh_dir}"
	chmod 700 "${ssh_dir}"
	touch "${authorized_keys}"
	chmod 600 "${authorized_keys}"

	if [[ -f "${authorized_keys}" ]]; then
		cp "${authorized_keys}" "${authorized_keys}.bak.$(date +%Y%m%d-%H%M%S)"
		echo "已备份原有 authorized_keys 文件"
	fi

	local added=0 valid=0 line
	while IFS= read -r line; do
		line="${line%$'\r'}"
		[[ -z "${line}" || "${line}" =~ ^# ]] && continue
		if ! is_valid_ssh_pubkey "${line}"; then
			continue
		fi
		((valid++))
		if ! grep -Fxq "${line}" "${authorized_keys}" 2>/dev/null; then
			echo "${line}" >> "${authorized_keys}"
			((added++))
		fi
	done < "${temp_file}"

	rm -f "${temp_file}"

	if (( valid == 0 )); then
		echo -e "${gl_hong}错误：从 URL 未解析到任何合法的 SSH 公钥，未修改 SSH 配置${gl_bai}" >&2
		return 1
	elif (( added > 0 )); then
		echo -e "${gl_lv}成功添加 ${added} 条新的公钥到 ${authorized_keys}${gl_bai}"
		sshkey_on
	else
		echo "没有新的公钥需要添加（共检测到 ${valid} 条，均已存在）"
		sshkey_on
	fi
}

fetch_github_ssh_keys() {
	local username="$1"
	local base_dir="${2:-$HOME}"

	if [[ -z "${username}" ]]; then
		read -e -p "请输入您的 GitHub 用户名（不含 @）: " username
	fi
	if [[ -z "${username}" ]]; then
		echo -e "${gl_hong}错误：GitHub 用户名不能为空${gl_bai}" >&2
		return 1
	fi

	fetch_remote_ssh_keys "${gh_https_url}github.com/${username}.keys" "${base_dir}"
}

sshkey_panel() {
	root_use || return 1
	while true; do
		clear
		local is_key_enabled
		if sshd -T 2>/dev/null | grep -qi '^pubkeyauthentication yes' ||
			grep -Eiq '^[[:space:]]*PubkeyAuthentication[[:space:]]+yes' /etc/ssh/sshd_config 2>/dev/null; then
			is_key_enabled="${gl_lv}已启用${gl_bai}"
		else
			is_key_enabled="${gl_hui}未启用${gl_bai}"
		fi

		echo -e "用户密钥登录模式 ${is_key_enabled}"
		echo "------------------------------------------------"
		echo "1. 生成新密钥对                  2. 手动输入已有公钥"
		echo "3. 从 GitHub 导入已有公钥        4. 从 URL 导入已有公钥"
		echo "5. 编辑公钥文件                  6. 查看本机密钥"
		echo "------------------------"
		echo "0. 返回主菜单"
		echo "------------------------"
		read -e -p "请输入你的选择: " key_choice
		case "$key_choice" in
			1) add_sshkey; break_end $? ;;
			2) import_sshkey; break_end $? ;;
			3) fetch_github_ssh_keys; break_end $? ;;
			4)
				read -e -p "请输入您的远端公钥 URL: " keys_url
				fetch_remote_ssh_keys "${keys_url}"
				break_end $?
				;;
			5)
				install nano
				nano "${HOME}/.ssh/authorized_keys"
				break_end 0
				;;
			6)
				echo "------------------------"
				echo "公钥信息 (${HOME}/.ssh/authorized_keys):"
				[ -f "${HOME}/.ssh/authorized_keys" ] && cat "${HOME}/.ssh/authorized_keys" || echo "（无）"
				echo "------------------------"
				echo "私钥信息 (${HOME}/.ssh/sshkey):"
				[ -f "${HOME}/.ssh/sshkey" ] && cat "${HOME}/.ssh/sshkey" || echo "（无）"
				echo "------------------------"
				break_end 0
				;;
			*) break ;;
		esac
	done
}

# ======================== 8. 节点代理部署（VLESS-Reality + Hysteria2） ========================
PROXY_DIR="/etc/shanvps/proxy"

proxy_arch() {
	case "$(uname -m)" in
		x86_64|amd64)  echo "amd64" ;;
		aarch64|arm64) echo "arm64" ;;
		*)             echo "" ;;
	esac
}

proxy_install_xray() {
	local arch asset url tmp_dir
	arch=$(proxy_arch)
	[ -n "$arch" ] || { echo -e "${gl_hong}不支持的 CPU 架构: $(uname -m)${gl_bai}"; return 1; }
	[ "$arch" = "amd64" ] && asset="Xray-linux-64.zip" || asset="Xray-linux-arm64-v8a.zip"
	url="${gh_proxy}github.com/XTLS/Xray-core/releases/latest/download/${asset}"

	install curl unzip || return 1
	mkdir -p "$PROXY_DIR"
	tmp_dir=$(mktemp -d /tmp/shanvps-xray.XXXXXX) || return 1
	echo -e "${gl_kjlan}正在下载官方 Xray-core (${asset})...${gl_bai}"
	if ! curl -fsSL --connect-timeout 15 --max-time 120 "$url" -o "${tmp_dir}/${asset}"; then
		echo -e "${gl_hong}错误: Xray-core 下载失败，国内机器可设置 GH_PROXY 后重试${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi
	if ! unzip -qo "${tmp_dir}/${asset}" xray -d "$tmp_dir" || [ ! -f "${tmp_dir}/xray" ]; then
		echo -e "${gl_hong}错误: Xray-core 解压失败${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi
	chmod +x "${tmp_dir}/xray"
	mv -f "${tmp_dir}/xray" "${PROXY_DIR}/xray"
	rm -rf -- "$tmp_dir"
	local ver
	ver=$("${PROXY_DIR}/xray" version 2>/dev/null | awk '/^Xray/{print $2}')
	echo -e "${gl_lv}已安装 Xray-core: v${ver:-unknown}${gl_bai}"
}

proxy_install_singbox() {
	local arch sb_ver asset url tmp_dir
	arch=$(proxy_arch)
	[ -n "$arch" ] || { echo -e "${gl_hong}不支持的 CPU 架构: $(uname -m)${gl_bai}"; return 1; }

	install curl tar || return 1
	mkdir -p "$PROXY_DIR"

	sb_ver=$(curl -fsSI --connect-timeout 10 --max-time 20 "https://github.com/SagerNet/sing-box/releases/latest" 2>/dev/null | awk -F'/tag/v' '/^[Ll]ocation:/{gsub(/\r/,"",$2); print $2; exit}')
	if [ -z "$sb_ver" ]; then
		sb_ver=$(curl -fsSL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/SagerNet/sing-box/releases/latest" 2>/dev/null | awk -F'"' '/"tag_name"/{sub(/^v/,"",$4); print $4; exit}')
	fi
	if [ -z "$sb_ver" ]; then
		echo -e "${gl_hong}错误: 获取 sing-box 最新版本失败${gl_bai}"
		return 1
	fi

	asset="sing-box-${sb_ver}-linux-${arch}.tar.gz"
	url="${gh_proxy}github.com/SagerNet/sing-box/releases/download/v${sb_ver}/${asset}"
	tmp_dir=$(mktemp -d /tmp/shanvps-sb.XXXXXX) || return 1
	echo -e "${gl_kjlan}正在下载官方 sing-box (${asset})...${gl_bai}"
	if ! curl -fsSL --connect-timeout 15 --max-time 120 "$url" -o "${tmp_dir}/${asset}"; then
		echo -e "${gl_hong}错误: sing-box 下载失败，国内机器可设置 GH_PROXY 后重试${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi
	if ! tar -xzf "${tmp_dir}/${asset}" -C "$tmp_dir"; then
		echo -e "${gl_hong}错误: sing-box 解压失败${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi
	local sb_bin
	sb_bin=$(find "$tmp_dir" -type f -name 'sing-box' | head -n 1)
	if [ -z "$sb_bin" ]; then
		echo -e "${gl_hong}错误: 未找到 sing-box 可执行文件${gl_bai}"
		rm -rf -- "$tmp_dir"
		return 1
	fi
	chmod +x "$sb_bin"
	mv -f "$sb_bin" "${PROXY_DIR}/sing-box"
	rm -rf -- "$tmp_dir"
	local ver
	ver=$("${PROXY_DIR}/sing-box" version 2>/dev/null | awk '/version/{print $NF; exit}')
	echo -e "${gl_lv}已安装 sing-box: v${ver:-$sb_ver}${gl_bai}"
}

proxy_setup_services() {
	local has_xr=0 has_sb=0
	[ -f "${PROXY_DIR}/xr.json" ] && [ -x "${PROXY_DIR}/xray" ] && has_xr=1
	[ -f "${PROXY_DIR}/sb.json" ] && [ -x "${PROXY_DIR}/sing-box" ] && has_sb=1

	if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
		if [ "$has_xr" -eq 1 ]; then
			cat > /etc/systemd/system/shanvps-xray.service <<EOF
[Unit]
Description=shanvps Xray-core Service (VLESS-Reality)
After=network.target nss-lookup.target

[Service]
Type=simple
ExecStart=${PROXY_DIR}/xray run -c ${PROXY_DIR}/xr.json
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
		fi
		if [ "$has_sb" -eq 1 ]; then
			cat > /etc/systemd/system/shanvps-singbox.service <<EOF
[Unit]
Description=shanvps sing-box Service (Hysteria2)
After=network.target nss-lookup.target

[Service]
Type=simple
ExecStart=${PROXY_DIR}/sing-box run -c ${PROXY_DIR}/sb.json
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
		fi
		systemctl daemon-reload
		if [ "$has_xr" -eq 1 ]; then
			systemctl enable shanvps-xray.service >/dev/null 2>&1 || true
			systemctl restart shanvps-xray.service || return 1
		fi
		if [ "$has_sb" -eq 1 ]; then
			systemctl enable shanvps-singbox.service >/dev/null 2>&1 || true
			systemctl restart shanvps-singbox.service || return 1
		fi
	elif command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1; then
		if [ "$has_xr" -eq 1 ]; then
			cat > /etc/init.d/shanvps-xray <<EOF
#!/sbin/openrc-run
name="shanvps-xray"
command="${PROXY_DIR}/xray"
command_args="run -c ${PROXY_DIR}/xr.json"
command_background=true
pidfile="/run/shanvps-xray.pid"
depend() { need net; }
EOF
			chmod +x /etc/init.d/shanvps-xray
			rc-update add shanvps-xray default >/dev/null 2>&1 || true
			rc-service shanvps-xray restart || return 1
		fi
		if [ "$has_sb" -eq 1 ]; then
			cat > /etc/init.d/shanvps-singbox <<EOF
#!/sbin/openrc-run
name="shanvps-singbox"
command="${PROXY_DIR}/sing-box"
command_args="run -c ${PROXY_DIR}/sb.json"
command_background=true
pidfile="/run/shanvps-singbox.pid"
depend() { need net; }
EOF
			chmod +x /etc/init.d/shanvps-singbox
			rc-update add shanvps-singbox default >/dev/null 2>&1 || true
			rc-service shanvps-singbox restart || return 1
		fi
	else
		if [ "$has_xr" -eq 1 ]; then
			pkill -f "${PROXY_DIR}/xray run" >/dev/null 2>&1 || true
			nohup "${PROXY_DIR}/xray" run -c "${PROXY_DIR}/xr.json" >/dev/null 2>&1 &
		fi
		if [ "$has_sb" -eq 1 ]; then
			pkill -f "${PROXY_DIR}/sing-box run" >/dev/null 2>&1 || true
			nohup "${PROXY_DIR}/sing-box" run -c "${PROXY_DIR}/sb.json" >/dev/null 2>&1 &
		fi
	fi
}

proxy_restart() {
	root_use || return 1
	if [ ! -f "${PROXY_DIR}/xr.json" ] && [ ! -f "${PROXY_DIR}/sb.json" ]; then
		echo -e "${gl_hong}尚未部署任何节点，请先执行部署。${gl_bai}"
		return 1
	fi
	proxy_setup_services || return 1
	echo -e "${gl_lv}节点服务已重启完成。${gl_bai}"
}

proxy_service_running() {
	local svc="$1" proc="$2"
	if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
		systemctl is-active --quiet "$svc" 2>/dev/null
	else
		pgrep -f "$proc" >/dev/null 2>&1
	fi
}

proxy_port_in_use() {
	local port="$1" proto="${2:-tcp}" ignore_proc="${3:-}" out
	command -v ss >/dev/null 2>&1 || return 1
	if [ "$proto" = "udp" ]; then
		out=$(ss -H -lunp "sport = :$port" 2>/dev/null)
	else
		out=$(ss -H -ltnp "sport = :$port" 2>/dev/null)
	fi
	[ -z "$out" ] && return 1
	if [ -n "$ignore_proc" ] && echo "$out" | grep -Eq "\"(${ignore_proc})\""; then
		return 1
	fi
	return 0
}

proxy_pick_free_port() {
	local proto="${1:-tcp}" exclude="${2:-}" p tries=0
	while [ "$tries" -lt 50 ]; do
		p=$(shuf -i 10000-65535 -n 1)
		if [ -n "$exclude" ] && [ "$p" = "$exclude" ]; then
			tries=$((tries + 1))
			continue
		fi
		if ! proxy_port_in_use "$p" "$proto"; then
			echo "$p"
			return 0
		fi
		tries=$((tries + 1))
	done
	shuf -i 10000-65535 -n 1
}

proxy_show_nodes() {
	local show_qr="${1:-0}"
	local has_vl=0 has_hy2=0
	[ -f "${PROXY_DIR}/xr.json" ] && [ -f "${PROXY_DIR}/port_vl" ] && has_vl=1
	[ -f "${PROXY_DIR}/sb.json" ] && [ -f "${PROXY_DIR}/port_hy2" ] && has_hy2=1

	if [ "$has_vl" -eq 0 ] && [ "$has_hy2" -eq 0 ]; then
		echo -e "${gl_hong}尚未部署任何节点，请先执行部署。${gl_bai}"
		return 1
	fi

	if [ "$show_qr" = "1" ] && ! command -v qrencode >/dev/null 2>&1; then
		if command -v apk >/dev/null 2>&1; then
			install libqrencode-tools 2>/dev/null || install qrencode 2>/dev/null || true
		else
			install qrencode 2>/dev/null || true
		fi
	fi

	local uuid host_tag server_ip v4 v6
	uuid=$(cat "${PROXY_DIR}/uuid")
	host_tag=$(uname -n)

	v4=$(curl -fsSL4 --max-time 3 https://ipinfo.io/ip 2>/dev/null | tr -d '\r\n')
	v6=$(curl -fsSL6 --max-time 3 https://v6.ipinfo.io/ip 2>/dev/null | tr -d '\r\n')
	if [ -n "$v4" ]; then
		server_ip="$v4"
	elif [ -n "$v6" ]; then
		server_ip="[${v6}]"
	else
		server_ip=$(hostname -I 2>/dev/null | awk '{print $1}')
	fi

	: > "${PROXY_DIR}/nodes.txt"
	echo "================================================"
	if [ "$has_vl" -eq 1 ]; then
		local port_vl sni_vl public_key short_id enkey vl_link
		port_vl=$(cat "${PROXY_DIR}/port_vl")
		sni_vl=$(cat "${PROXY_DIR}/sni_vl")
		public_key=$(cat "${PROXY_DIR}/public_key")
		short_id=$(cat "${PROXY_DIR}/short_id")
		enkey=$(cat "${PROXY_DIR}/enkey" 2>/dev/null || echo "none")
		[ -z "$enkey" ] && enkey="none"
		vl_link="vless://${uuid}@${server_ip}:${port_vl}?encryption=${enkey}&flow=xtls-rprx-vision&security=reality&sni=${sni_vl}&fp=chrome&pbk=${public_key}&sid=${short_id}&type=tcp&headerType=none#vl-reality-${host_tag}"
		echo "$vl_link" >> "${PROXY_DIR}/nodes.txt"
		echo -e "${gl_kjlan}【VLESS-TCP-Reality-Vision】${gl_bai} 端口: ${gl_huang}${port_vl}${gl_bai} | SNI: ${gl_huang}${sni_vl}${gl_bai}"
		echo "$vl_link"
		if [ "$show_qr" = "1" ] && command -v qrencode >/dev/null 2>&1; then
			qrencode -t ANSIUTF8 "$vl_link"
		fi
		echo
	fi

	if [ "$has_hy2" -eq 1 ]; then
		local port_hy2 hy2_link
		port_hy2=$(cat "${PROXY_DIR}/port_hy2")
		hy2_link="hysteria2://${uuid}@${server_ip}:${port_hy2}?security=tls&alpn=h3&insecure=1&allowInsecure=1&sni=www.bing.com#hy2-${host_tag}"
		echo "$hy2_link" >> "${PROXY_DIR}/nodes.txt"
		echo -e "${gl_kjlan}【Hysteria2】${gl_bai} 端口: ${gl_huang}${port_hy2}${gl_bai} | SNI: ${gl_huang}www.bing.com${gl_bai}"
		echo "$hy2_link"
		if [ "$show_qr" = "1" ] && command -v qrencode >/dev/null 2>&1; then
			qrencode -t ANSIUTF8 "$hy2_link"
		fi
		echo
	fi

	echo "================================================"
	echo -e "${gl_kjlan}Base64 聚合订阅内容：${gl_bai}"
	base64 -w0 "${PROXY_DIR}/nodes.txt" 2>/dev/null || base64 "${PROXY_DIR}/nodes.txt" | tr -d '\n'
	echo
	echo "================================================"
	if [ -n "$v4" ] && [ -n "$v6" ]; then
		echo -e "${gl_hui}检测到双栈服务器（IPv4: ${v4} | IPv6: ${v6}），当前节点默认使用 IPv4。${gl_bai}"
	fi
}

proxy_install() {
	root_use || return 1
	local mode="${1:-both}" noninteractive="${2:-}"
	local do_vl=0 do_hy2=0
	case "$mode" in
		both)  do_vl=1; do_hy2=1 ;;
		vless) do_vl=1 ;;
		hy2)   do_hy2=1 ;;
		*)     echo -e "${gl_hong}未知部署模式: ${mode}${gl_bai}"; return 1 ;;
	esac

	local in_vlpt="${vlpt:-}" in_hypt="${hypt:-}" in_sni="${reym:-}"
	local port_vl="" port_hy2="" sni_vl="" uuid=""

	if [ "$noninteractive" != "--noninteractive" ]; then
		case "$mode" in
			both)  echo "部署 VLESS-Reality-Vision + Hysteria2 节点" ;;
			vless) echo "仅部署 VLESS-Reality-Vision 节点" ;;
			hy2)   echo "仅部署 Hysteria2 节点" ;;
		esac
		echo "------------------------------------------------"
		if [ "$do_vl" -eq 1 ]; then
			read -e -p "VLESS-Reality 端口（回车随机 10000-65535）: " in_vlpt
			read -e -p "Reality 伪装域名 SNI（回车默认 apple.com）: " in_sni
		fi
		if [ "$do_hy2" -eq 1 ]; then
			read -e -p "Hysteria2 端口（回车随机 10000-65535）: " in_hypt
		fi
	fi

	if [ "$do_vl" -eq 1 ]; then
		if [ -n "$in_vlpt" ]; then
			[[ "$in_vlpt" =~ ^[0-9]{1,5}$ ]] && [ "$in_vlpt" -ge 1 ] && [ "$in_vlpt" -le 65535 ] || {
				echo -e "${gl_hong}错误: VLESS 端口无效${gl_bai}"; return 1
			}
			port_vl=$((10#$in_vlpt))
			if proxy_port_in_use "$port_vl" tcp "xray"; then
				echo -e "${gl_hong}错误: TCP 端口 ${port_vl} 已被其他进程占用${gl_bai}"
				return 1
			fi
		else
			local ex_hy2=""
			[ -f "${PROXY_DIR}/port_hy2" ] && ex_hy2=$(cat "${PROXY_DIR}/port_hy2" 2>/dev/null)
			port_vl=$(proxy_pick_free_port tcp "$ex_hy2")
		fi
		sni_vl="${in_sni:-apple.com}"
	fi

	if [ "$do_hy2" -eq 1 ]; then
		if [ -n "$in_hypt" ]; then
			[[ "$in_hypt" =~ ^[0-9]{1,5}$ ]] && [ "$in_hypt" -ge 1 ] && [ "$in_hypt" -le 65535 ] || {
				echo -e "${gl_hong}错误: Hysteria2 端口无效${gl_bai}"; return 1
			}
			port_hy2=$((10#$in_hypt))
			if [ -n "$port_vl" ] && [ "$port_hy2" = "$port_vl" ]; then
				echo -e "${gl_hong}错误: Hysteria2 端口不能与 VLESS 端口相同${gl_bai}"
				return 1
			fi
			if proxy_port_in_use "$port_hy2" udp "sing-box"; then
				echo -e "${gl_hong}错误: UDP 端口 ${port_hy2} 已被其他进程占用${gl_bai}"
				return 1
			fi
		else
			local ex_vl="$port_vl"
			[ -z "$ex_vl" ] && [ -f "${PROXY_DIR}/port_vl" ] && ex_vl=$(cat "${PROXY_DIR}/port_vl" 2>/dev/null)
			port_hy2=$(proxy_pick_free_port udp "$ex_vl")
		fi
	fi

	mkdir -p "$PROXY_DIR"

	if [ "$do_vl" -eq 1 ]; then
		[ -x "${PROXY_DIR}/xray" ] || proxy_install_xray || return 1
	fi
	if [ "$do_hy2" -eq 1 ]; then
		install openssl || return 1
		[ -x "${PROXY_DIR}/sing-box" ] || proxy_install_singbox || return 1
	fi

	# 生成 UUID（复用已有或新建）
	if [ -s "${PROXY_DIR}/uuid" ]; then
		uuid=$(cat "${PROXY_DIR}/uuid")
	elif [ -x "${PROXY_DIR}/xray" ]; then
		uuid=$("${PROXY_DIR}/xray" uuid)
		echo "$uuid" > "${PROXY_DIR}/uuid"
	elif [ -x "${PROXY_DIR}/sing-box" ]; then
		uuid=$("${PROXY_DIR}/sing-box" generate uuid)
		echo "$uuid" > "${PROXY_DIR}/uuid"
	else
		uuid=$(cat /proc/sys/kernel/random/uuid)
		echo "$uuid" > "${PROXY_DIR}/uuid"
	fi

	# 配置 VLESS-Reality
	if [ "$do_vl" -eq 1 ]; then
		local key_pair private_key public_key short_id vlkey dekey enkey
		key_pair=$("${PROXY_DIR}/xray" x25519)
		private_key=$(echo "$key_pair" | awk -F':' '/PrivateKey|Private key/ {print $2; exit}' | xargs)
		public_key=$(echo "$key_pair" | awk -F':' '/Password|Public key/ {print $2; exit}' | xargs)
		short_id=$(head -c 4 /dev/urandom | od -An -tx1 | tr -d ' \n')
		if [ -z "$private_key" ] || [ -z "$public_key" ]; then
			echo -e "${gl_hong}错误: 生成 Reality x25519 密钥失败${gl_bai}"
			return 1
		fi

		dekey="none"
		enkey="none"
		if vlkey=$("${PROXY_DIR}/xray" vlessenc 2>/dev/null); then
			local tmp_de tmp_en
			tmp_de=$(echo "$vlkey" | grep '"decryption":' | sed -n '2p' | cut -d' ' -f2- | tr -d '", ')
			tmp_en=$(echo "$vlkey" | grep '"encryption":' | sed -n '2p' | cut -d' ' -f2- | tr -d '", ')
			if [ -n "$tmp_de" ] && [ -n "$tmp_en" ]; then
				dekey="$tmp_de"
				enkey="$tmp_en"
			fi
		fi

		echo "$port_vl" > "${PROXY_DIR}/port_vl"
		echo "$sni_vl" > "${PROXY_DIR}/sni_vl"
		echo "$private_key" > "${PROXY_DIR}/private_key"
		echo "$public_key" > "${PROXY_DIR}/public_key"
		echo "$short_id" > "${PROXY_DIR}/short_id"
		echo "$dekey" > "${PROXY_DIR}/dekey"
		echo "$enkey" > "${PROXY_DIR}/enkey"

		cat > "${PROXY_DIR}/xr.json" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "reality-vision",
      "listen": "::",
      "port": ${port_vl},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${uuid}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "${dekey}"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "dest": "${sni_vl}:443",
          "serverNames": [
            "${sni_vl}"
          ],
          "privateKey": "${private_key}",
          "shortIds": [
            "${short_id}"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "metadataOnly": false
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    }
  ]
}
EOF
		"${PROXY_DIR}/xray" run -test -c "${PROXY_DIR}/xr.json" >/dev/null 2>&1 || {
			echo -e "${gl_hong}错误: Xray 配置文件校验失败${gl_bai}"
			"${PROXY_DIR}/xray" run -test -c "${PROXY_DIR}/xr.json"
			return 1
		}
		if command -v iptables >/dev/null 2>&1; then
			open_port "$port_vl" >/dev/null 2>&1 || true
		fi
	fi

	# 配置 Hysteria2
	if [ "$do_hy2" -eq 1 ]; then
		if [ ! -s "${PROXY_DIR}/cert.crt" ] || [ ! -s "${PROXY_DIR}/private.key" ]; then
			openssl ecparam -genkey -name prime256v1 -out "${PROXY_DIR}/private.key" >/dev/null 2>&1 || return 1
			openssl req -new -x509 -days 36500 -key "${PROXY_DIR}/private.key" -out "${PROXY_DIR}/cert.crt" -subj "/CN=www.bing.com" >/dev/null 2>&1 || return 1
		fi

		echo "$port_hy2" > "${PROXY_DIR}/port_hy2"

		cat > "${PROXY_DIR}/sb.json" <<EOF
{
  "log": {
    "level": "warn"
  },
  "inbounds": [
    {
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": "::",
      "listen_port": ${port_hy2},
      "users": [
        {
          "password": "${uuid}"
        }
      ],
      "tls": {
        "enabled": true,
        "alpn": [
          "h3"
        ],
        "certificate_path": "${PROXY_DIR}/cert.crt",
        "key_path": "${PROXY_DIR}/private.key"
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "final": "direct"
  }
}
EOF
		"${PROXY_DIR}/sing-box" check -c "${PROXY_DIR}/sb.json" >/dev/null 2>&1 || {
			echo -e "${gl_hong}错误: sing-box 配置文件校验失败${gl_bai}"
			"${PROXY_DIR}/sing-box" check -c "${PROXY_DIR}/sb.json"
			return 1
		}
		if command -v iptables >/dev/null 2>&1; then
			open_port "$port_hy2" >/dev/null 2>&1 || true
		fi
	fi

	proxy_setup_services || return 1
	sleep 1
	echo -e "${gl_lv}部署完成！${gl_bai}"
	proxy_show_nodes
}

proxy_update_cores() {
	root_use || return 1
	local updated=0
	if [ -x "${PROXY_DIR}/xray" ]; then
		proxy_install_xray || return 1
		updated=1
	fi
	if [ -x "${PROXY_DIR}/sing-box" ]; then
		proxy_install_singbox || return 1
		updated=1
	fi
	if [ "$updated" -eq 0 ]; then
		echo -e "${gl_huang}尚未安装任何内核，请先部署节点。${gl_bai}"
		return 1
	fi
	proxy_restart || return 1
}

proxy_uninstall() {
	root_use || return 1
	local target="${1:-all}"
	local del_vl=0 del_hy2=0
	case "$target" in
		all)   del_vl=1; del_hy2=1 ;;
		vless) del_vl=1 ;;
		hy2)   del_hy2=1 ;;
		*)     echo -e "${gl_hong}未知卸载目标: ${target}${gl_bai}"; return 1 ;;
	esac

	if [ "$del_vl" -eq 1 ]; then
		if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
			systemctl disable --now shanvps-xray.service >/dev/null 2>&1 || true
			rm -f /etc/systemd/system/shanvps-xray.service
			systemctl daemon-reload >/dev/null 2>&1 || true
		elif command -v rc-service >/dev/null 2>&1; then
			rc-service shanvps-xray stop >/dev/null 2>&1 || true
			rc-update del shanvps-xray default >/dev/null 2>&1 || true
			rm -f /etc/init.d/shanvps-xray
		else
			pkill -f "${PROXY_DIR}/xray run" >/dev/null 2>&1 || true
		fi
		rm -f "${PROXY_DIR}/xray" "${PROXY_DIR}/xr.json" "${PROXY_DIR}/port_vl" "${PROXY_DIR}/sni_vl" \
			"${PROXY_DIR}/private_key" "${PROXY_DIR}/public_key" "${PROXY_DIR}/short_id" \
			"${PROXY_DIR}/dekey" "${PROXY_DIR}/enkey"
	fi

	if [ "$del_hy2" -eq 1 ]; then
		if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
			systemctl disable --now shanvps-singbox.service >/dev/null 2>&1 || true
			rm -f /etc/systemd/system/shanvps-singbox.service
			systemctl daemon-reload >/dev/null 2>&1 || true
		elif command -v rc-service >/dev/null 2>&1; then
			rc-service shanvps-singbox stop >/dev/null 2>&1 || true
			rc-update del shanvps-singbox default >/dev/null 2>&1 || true
			rm -f /etc/init.d/shanvps-singbox
		else
			pkill -f "${PROXY_DIR}/sing-box run" >/dev/null 2>&1 || true
		fi
		rm -f "${PROXY_DIR}/sing-box" "${PROXY_DIR}/sb.json" "${PROXY_DIR}/port_hy2" \
			"${PROXY_DIR}/cert.crt" "${PROXY_DIR}/private.key"
	fi

	if [ "$target" = "all" ] || { [ ! -f "${PROXY_DIR}/xr.json" ] && [ ! -f "${PROXY_DIR}/sb.json" ]; }; then
		rm -rf -- "$PROXY_DIR"
	fi

	case "$target" in
		all)   echo -e "${gl_lv}已彻底卸载全部代理节点及相关文件。${gl_bai}" ;;
		vless) echo -e "${gl_lv}已卸载 VLESS-Reality 节点。${gl_bai}" ;;
		hy2)   echo -e "${gl_lv}已卸载 Hysteria2 节点。${gl_bai}" ;;
	esac
}

proxy_panel() {
	root_use || return 1
	while true; do
		clear
		local xr_st="${gl_hui}未运行${gl_bai}" sb_st="${gl_hui}未运行${gl_bai}"
		proxy_service_running shanvps-xray.service "${PROXY_DIR}/xray run" && xr_st="${gl_lv}运行中${gl_bai}"
		proxy_service_running shanvps-singbox.service "${PROXY_DIR}/sing-box run" && sb_st="${gl_lv}运行中${gl_bai}"

		echo -e "代理部署管理（VLESS-Reality / Hysteria2）"
		echo -e "状态: VLESS(Xray) [${xr_st}]  |  Hysteria2(sing-box) [${sb_st}]"
		echo "------------------------------------------------"
		echo "1. 同时部署 VLESS-Reality + Hysteria2"
		echo "2. 仅部署 VLESS-Reality"
		echo "3. 仅部署 Hysteria2"
		echo "------------------------"
		echo "4. 查看节点链接与 Base64 订阅"
		echo "5. 查看节点二维码（终端扫码导入）"
		echo "6. 重启节点服务"
		echo "7. 更新官方内核（Xray / sing-box）"
		echo "------------------------"
		echo "8. 仅卸载 VLESS-Reality"
		echo "9. 仅卸载 Hysteria2"
		echo "10. 一键卸载全部代理节点"
		echo "------------------------"
		echo "0. 返回主菜单"
		echo "------------------------"
		read -e -p "请输入你的选择: " p_choice
		case "$p_choice" in
			1)  proxy_install both; break_end $? ;;
			2)  proxy_install vless; break_end $? ;;
			3)  proxy_install hy2; break_end $? ;;
			4)  proxy_show_nodes 0; break_end $? ;;
			5)  proxy_show_nodes 1; break_end $? ;;
			6)  proxy_restart; break_end $? ;;
			7)  proxy_update_cores; break_end $? ;;
			8)  proxy_uninstall vless; break_end $? ;;
			9)  proxy_uninstall hy2; break_end $? ;;
			10) proxy_uninstall all; break_end $? ;;
			*)  break ;;
		esac
	done
}

# ======================== 快捷键与脚本更新 ========================
install_shortcut() {
	[ "$EUID" -eq 0 ] || return 0
	[ -x "$SHORTCUT_BIN" ] && return 0

	mkdir -p /usr/local/bin
	local tmp_script
	tmp_script=$(mktemp /tmp/shanvps-install.XXXXXX) || return 1

	if [ -f "$0" ] && [[ "$0" != /dev/fd/* ]] && [[ "$0" != /proc/self/fd/* ]]; then
		cp -f "$0" "$tmp_script" || { rm -f "$tmp_script"; return 1; }
	else
		curl -fsSL -H 'Cache-Control: no-cache' -H 'Pragma: no-cache' --connect-timeout 10 --max-time 30 "${SCRIPT_URL}?t=$(date +%s)" -o "$tmp_script" 2>/dev/null || {
			rm -f "$tmp_script"
			return 1
		}
	fi

	if bash -n "$tmp_script" 2>/dev/null; then
		chmod +x "$tmp_script"
		mv -f "$tmp_script" "$SHORTCUT_BIN"
		ln -sf "$SHORTCUT_BIN" /usr/bin/k 2>/dev/null || true
	else
		rm -f "$tmp_script"
		return 1
	fi
}

self_update() {
	root_use || return 1
	echo -e "${gl_kjlan}正在检查并更新 shanvps.sh...${gl_bai}"
	local tmp_script new_v update_url
	tmp_script=$(mktemp /tmp/shanvps-update.XXXXXX) || return 1
	update_url="${SCRIPT_URL}?t=$(date +%s)"
	if ! curl -fsSL -H 'Cache-Control: no-cache' -H 'Pragma: no-cache' --connect-timeout 10 --max-time 30 "$update_url" -o "$tmp_script"; then
		echo -e "${gl_hong}错误: 下载最新脚本失败，国内机器可设置 GH_PROXY 后重试${gl_bai}"
		rm -f "$tmp_script"
		return 1
	fi
	if ! bash -n "$tmp_script" 2>/dev/null; then
		echo -e "${gl_hong}错误: 下载的脚本语法校验未通过，已取消更新${gl_bai}"
		rm -f "$tmp_script"
		return 1
	fi
	new_v=$(grep -m1 '^sh_v=' "$tmp_script" | cut -d'"' -f2)
	mkdir -p /usr/local/bin
	chmod +x "$tmp_script"
	mv -f "$tmp_script" "$SHORTCUT_BIN"
	ln -sf "$SHORTCUT_BIN" /usr/bin/k 2>/dev/null || true
	hash -r 2>/dev/null || true
	echo -e "${gl_lv}更新完成！当前版本: v${new_v:-latest}（快捷命令: k）${gl_bai}"
	sleep 1
	exec "$SHORTCUT_BIN"
}

self_uninstall() {
	root_use || return 1
	local confirm
	read -e -p "确定卸载 shanvps 脚本快捷命令 (k) 吗？（不会删除已部署的代理或系统配置）(y/N): " confirm
	case "$confirm" in
		[Yy])
			rm -f "$SHORTCUT_BIN"
			if [ -L /usr/bin/k ] && [ "$(readlink /usr/bin/k 2>/dev/null)" = "$SHORTCUT_BIN" ]; then
				rm -f /usr/bin/k
			fi
			hash -r 2>/dev/null || true
			echo -e "${gl_lv}已卸载 shanvps 快捷命令 (k)。${gl_bai}"
			exit 0
			;;
		*)
			echo "已取消卸载"
			;;
	esac
}

# ======================== 主菜单 ========================
main_menu() {
	while true; do
		clear
		echo -e "${gl_kjlan}╭───────────────────────────────────╮${gl_bai}"
		echo -e "${gl_kjlan}│${gl_bai}  ${gl_huang}◆${gl_bai} ${gl_kjlan}SHANVPS${gl_bai}  ·  ${gl_lv}v${sh_v}${gl_bai}             ${gl_kjlan}│${gl_bai}"
		echo -e "${gl_kjlan}│${gl_bai}  轻量 Linux 管理脚本   快捷键: ${gl_huang}k${gl_bai}  ${gl_kjlan}│${gl_bai}"
		echo -e "${gl_kjlan}╰───────────────────────────────────╯${gl_bai}"
		echo -e "${gl_kjlan} 1. ${gl_bai}系统信息"
		echo -e "${gl_kjlan} 2. ${gl_bai}更新系统"
		echo -e "${gl_kjlan} 3. ${gl_bai}一键重装"
		echo -e "${gl_kjlan} 4. ${gl_bai}一键调优"
		echo -e "${gl_kjlan} 5. ${gl_bai}修改主机名"
		echo -e "${gl_kjlan} 6. ${gl_bai}命令行美化"
		echo -e "${gl_kjlan} 7. ${gl_bai}密钥登录"
		echo -e "${gl_kjlan} 8. ${gl_bai}代理部署"
		echo -e "${gl_kjlan}─────────────────────────────────────${gl_bai}"
		echo -e "${gl_kjlan}00. ${gl_bai}更新脚本        ${gl_kjlan}99. ${gl_bai}卸载脚本"
		echo -e "${gl_kjlan} 0. ${gl_bai}退出脚本"
		echo -e "${gl_kjlan}─────────────────────────────────────${gl_bai}"
		read -e -p "请输入你的选择: " choice

		case "$choice" in
			1)  linux_info; break_end $? ;;
			2)  clear; linux_update; break_end $? ;;
			3)  dd_xitong || break_end $? ;;
			4)  one_click_tuning; break_end $? ;;
			5)  change_hostname || break_end $? ;;
			6)  shell_bianse ;;
			7)  sshkey_panel || break_end $? ;;
			8)  proxy_panel || break_end $? ;;
			00) self_update || break_end $? ;;
			99) self_uninstall || break_end $? ;;
			0)  clear; exit 0 ;;
			*)  echo "无效的输入!"; sleep 1 ;;
		esac
	done
}

# ======================== 入口（支持交互或子命令） ========================
case "${1:-}" in
	uninstall|99) ;;
	*) install_shortcut >/dev/null 2>&1 || true ;;
esac

if [ "$#" -eq 0 ]; then
	main_menu
else
	case "$1" in
		info|1)        linux_info ;;
		update|2)      linux_update ;;
		dd|3)          dd_xitong ;;
		tune|4)        one_click_tuning ;;
		hostname|5)    change_hostname ;;
		beautify|6)    shell_bianse ;;
		proxy|8)
			shift
			case "${1:-}" in
				"")        proxy_panel ;;
				install)
					shift
					case "${1:-}" in
						vless|hy2|both) proxy_install "$1" --noninteractive ;;
						"")
							if [ -n "${vlpt+x}" ] && [ -z "${hypt+x}" ]; then
								proxy_install vless --noninteractive
							elif [ -n "${hypt+x}" ] && [ -z "${vlpt+x}" ]; then
								proxy_install hy2 --noninteractive
							else
								proxy_install both --noninteractive
							fi
							;;
						*)
							echo "用法: k proxy install [both|vless|hy2]"
							exit 1
							;;
					esac
					;;
				list)      proxy_show_nodes 0 ;;
				qr)        proxy_show_nodes 1 ;;
				restart)   proxy_restart ;;
				update)    proxy_update_cores ;;
				del)
					shift
					case "${1:-all}" in
						all|vless|hy2) proxy_uninstall "${1:-all}" ;;
						*)
							echo "用法: k proxy del [all|vless|hy2]"
							exit 1
							;;
					esac
					;;
				*)
					echo "用法: k proxy [install [both|vless|hy2]|list|qr|restart|update|del [all|vless|hy2]]"
					echo "支持环境变量: vlpt=<端口> hypt=<端口> reym=<SNI域名> k proxy install"
					exit 1
					;;
			esac
			;;
		self-update|00) self_update ;;
		uninstall|99)   self_uninstall ;;
		sshkey|7)
			shift
			case "${1:-}" in
				"")         sshkey_panel ;;
				github)     shift; fetch_github_ssh_keys "$1" ;;
				http://*|https://*) fetch_remote_ssh_keys "$1" ;;
				ssh-*)      import_sshkey "$1" ;;
				*)
					echo "用法: k sshkey [github <user> | <url> | \"<pubkey>\"]"
					exit 1
					;;
			esac
			;;
		-h|--help|help)
			echo "用法: k [info|update|dd|tune|hostname|beautify|sshkey|proxy|self-update|uninstall]"
			echo "不带参数运行则进入交互式主菜单。"
			;;
		*)
			echo "未知参数: $1"
			echo "用法: k [info|update|dd|tune|hostname|beautify|sshkey|proxy|self-update|uninstall]"
			exit 1
			;;
	esac
fi
