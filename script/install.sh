#!/bin/bash
set -o pipefail

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
plain='\033[0m'

cur_dir=$(pwd)
repo="trantuan668/znetnode"

# check root
[[ $EUID -ne 0 ]] && echo -e "${red}Lỗi:${plain} Bắt buộc phải sử dụng người dùng root để chạy script này!\n" && exit 1

# check os
if [[ -f /etc/redhat-release ]]; then
    release="centos"
elif cat /etc/issue | grep -Eqi "alpine"; then
    release="alpine"
elif cat /etc/issue | grep -Eqi "debian"; then
    release="debian"
elif cat /etc/issue | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /etc/issue | grep -Eqi "centos|red hat|redhat|rocky|alma|oracle linux"; then
    release="centos"
elif cat /proc/version | grep -Eqi "debian"; then
    release="debian"
elif cat /proc/version | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /proc/version | grep -Eqi "centos|red hat|redhat|rocky|alma|oracle linux"; then
    release="centos"
elif cat /proc/version | grep -Eqi "arch"; then
    release="arch"
else
    echo -e "${red}Không phát hiện được phiên bản hệ thống, vui lòng liên hệ tác giả script!${plain}\n" && exit 1
fi

########################
# Phân tích tham số
########################
VERSION_ARG=""
API_HOST_ARG=""
NODE_ID_ARG=""
API_KEY_ARG=""

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --api-host)
                API_HOST_ARG="$2"; shift 2 ;;
            --node-id)
                NODE_ID_ARG="$2"; shift 2 ;;
            --api-key)
                API_KEY_ARG="$2"; shift 2 ;;
            -h|--help)
                echo "Cách dùng: $0 [Phiên bản] [--api-host URL] [--node-id ID] [--api-key KEY]"
                exit 0 ;;
            --*)
                echo "Tham số không xác định: $1"; exit 1 ;;
            *)
                # Tương thích tham số vị trí đầu tiên làm số phiên bản
                if [[ -z "$VERSION_ARG" ]]; then
                    VERSION_ARG="$1"; shift
                else
                    shift
                fi ;;
        esac
    done
}

arch=$(uname -m)

if [[ $arch == "x86_64" || $arch == "x64" || $arch == "amd64" ]]; then
    arch="64"
elif [[ $arch == "aarch64" || $arch == "arm64" ]]; then
    arch="arm64-v8a"
elif [[ $arch == "s390x" ]]; then
    arch="s390x"
else
    arch="64"
    echo -e "${red}Phát hiện kiến trúc thất bại, sử dụng kiến trúc mặc định: ${arch}${plain}"
fi

if [ "$(getconf WORD_BIT)" != '32' ] && [ "$(getconf LONG_BIT)" != '64' ] ; then
    echo "Phần mềm này không hỗ trợ hệ thống 32-bit (x86), vui lòng sử dụng hệ thống 64-bit (x86_64). Nếu phát hiện sai sót, vui lòng liên hệ tác giả."
    exit 2
fi

# os version
if [[ -f /etc/os-release ]]; then
    os_version=$(awk -F'[= ."]' '/VERSION_ID/{print $3}' /etc/os-release)
fi
if [[ -z "$os_version" && -f /etc/lsb-release ]]; then
    os_version=$(awk -F'[= ."]+' '/DISTRIB_RELEASE/{print $2}' /etc/lsb-release)
fi

if [[ x"${release}" == x"centos" ]]; then
    if [[ ${os_version} -le 6 ]]; then
        echo -e "${red}Vui lòng sử dụng hệ thống CentOS 7 hoặc cao hơn!${plain}\n" && exit 1
    fi
    if [[ ${os_version} -eq 7 ]]; then
        echo -e "${red}Lưu ý: CentOS 7 không thể sử dụng giao thức hysteria1/2!${plain}\n"
    fi
elif [[ x"${release}" == x"ubuntu" ]]; then
    if [[ ${os_version} -lt 16 ]]; then
        echo -e "${red}Vui lòng sử dụng hệ thống Ubuntu 16 hoặc cao hơn!${plain}\n" && exit 1
    fi
elif [[ x"${release}" == x"debian" ]]; then
    if [[ ${os_version} -lt 8 ]]; then
        echo -e "${red}Vui lòng sử dụng hệ thống Debian 8 hoặc cao hơn!${plain}\n" && exit 1
    fi
fi

install_base() {
    # Phiên bản tối ưu: Kiểm tra và cài đặt gói hàng loạt, giảm cuộc gọi hệ thống
    need_install_apt() {
        local packages=("$@")
        local missing=()
        
        # Kiểm tra hàng loạt các gói đã cài đặt
        local installed_list=$(dpkg-query -W -f='${Package}\n' 2>/dev/null | sort)
        
        for p in "${packages[@]}"; do
            if ! echo "$installed_list" | grep -q "^${p}$"; then
                missing+=("$p")
            fi
        done
        
        if [[ ${#missing[@]} -gt 0 ]]; then
            echo "Cài đặt các gói còn thiếu: ${missing[*]}"
            apt-get update -y >/dev/null 2>&1
            DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" >/dev/null 2>&1
        fi
    }

    need_install_yum() {
        local packages=("$@")
        local missing=()
        
        # Kiểm tra hàng loạt các gói đã cài đặt
        local installed_list=$(rpm -qa --qf '%{NAME}\n' 2>/dev/null | sort)
        
        for p in "${packages[@]}"; do
            if ! echo "$installed_list" | grep -q "^${p}$"; then
                missing+=("$p")
            fi
        done
        
        if [[ ${#missing[@]} -gt 0 ]]; then
            echo "Cài đặt các gói còn thiếu: ${missing[*]}"
            yum install -y "${missing[@]}" >/dev/null 2>&1
        fi
    }

    need_install_apk() {
        local packages=("$@")
        local missing=()
        
        # Kiểm tra hàng loạt các gói đã cài đặt
        local installed_list=$(apk info 2>/dev/null | sort)
        
        for p in "${packages[@]}"; do
            if ! echo "$installed_list" | grep -q "^${p}$"; then
                missing+=("$p")
            fi
        done
        
        if [[ ${#missing[@]} -gt 0 ]]; then
            echo "Cài đặt các gói còn thiếu: ${missing[*]}"
            apk add --no-cache "${missing[@]}" >/dev/null 2>&1
        fi
    }

    # Cài đặt tất cả các gói bắt buộc cùng một lúc
    if [[ x"${release}" == x"centos" ]]; then
        # Kiểm tra và cài đặt epel-release
        if ! rpm -q epel-release >/dev/null 2>&1; then
            echo "Đang cài đặt kho EPEL..."
            yum install -y epel-release >/dev/null 2>&1
        fi
        need_install_yum wget curl unzip tar cronie socat ca-certificates pv jq
        update-ca-trust force-enable >/dev/null 2>&1 || true
    elif [[ x"${release}" == x"alpine" ]]; then
        need_install_apk wget curl unzip tar socat ca-certificates pv jq
        update-ca-certificates >/dev/null 2>&1 || true
    elif [[ x"${release}" == x"debian" ]]; then
        need_install_apt wget curl unzip tar cron socat ca-certificates pv jq
        update-ca-certificates >/dev/null 2>&1 || true
    elif [[ x"${release}" == x"ubuntu" ]]; then
        need_install_apt wget curl unzip tar cron socat ca-certificates pv jq
        update-ca-certificates >/dev/null 2>&1 || true
    elif [[ x"${release}" == x"arch" ]]; then
        echo "Đang cập nhật cơ sở dữ liệu gói..."
        pacman -Sy --noconfirm >/dev/null 2>&1
        # --needed sẽ bỏ qua các gói đã được cài đặt, rất hiệu quả
        echo "Đang cài đặt các gói bắt buộc..."
        pacman -S --noconfirm --needed wget curl unzip tar cronie socat ca-certificates pv jq >/dev/null 2>&1
    fi
}

# 0: running, 1: not running, 2: not installed
check_status() {
    if [[ ! -f /usr/local/znetnode/znetnode ]]; then
        return 2
    fi
    if [[ x"${release}" == x"alpine" ]]; then
        temp=$(service znetnode status | awk '{print $3}')
        if [[ x"${temp}" == x"started" ]]; then
            return 0
        else
            return 1
        fi
    else
        temp=$(systemctl status znetnode | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
        if [[ x"${temp}" == x"running" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

generate_znetnode_config() {
        local api_host="$1"
        local node_id="$2"
        local api_key="$3"

        mkdir -p /etc/znetnode >/dev/null 2>&1
        cat > /etc/znetnode/config.json <<EOF
{
    "Log": {
        "Level": "error",
        "Output": "",
        "Access": ""
    },
    "Nodes": [
        {
            "ApiHost": "${api_host}",
            "NodeID": ${node_id},
            "ApiKey": "${api_key}",
            "Timeout": 15
        }
    ]
}
EOF
        chmod 600 /etc/znetnode/config.json
        echo -e "${green}Đã tạo xong tệp cấu hình ZNetNode, đang khởi động lại dịch vụ...${plain}"
        if [[ x"${release}" == x"alpine" ]]; then
            service znetnode restart
        else
            systemctl restart znetnode
        fi
        sleep 2
        check_status
        echo -e ""
        if [[ $? == 0 ]]; then
            echo -e "${green}znetnode khởi động lại thành công${plain}"
        else
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng sử dụng lệnh 'znetnode log' để kiểm tra nhật ký lỗi${plain}"
        fi
}

install_znetnode() {
    local version_param="$1"
    if [[ -e /usr/local/znetnode/ ]]; then
        rm -rf /usr/local/znetnode/
    fi

    mkdir /usr/local/znetnode/ -p
    cd /usr/local/znetnode/

    if  [[ -z "$version_param" ]] ; then
        last_version=$(curl -Ls "https://api.github.com/repos/${repo}/releases/latest" | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
        if [[ ! -n "$last_version" ]]; then
            echo -e "${red}Phát hiện phiên bản znetnode thất bại: repo ${repo} chưa có GitHub Release mới nhất hoặc GitHub API đang giới hạn. Vui lòng tạo release hoặc chỉ định phiên bản cài đặt thủ công.${plain}"
            exit 1
        fi
        echo -e "${green}Phát hiện phiên bản mới nhất: ${last_version}, bắt đầu cài đặt...${plain}"
        url="https://github.com/${repo}/releases/download/${last_version}/znetnode-linux-${arch}.zip"
        curl -fsL "$url" | pv -s 30M -W -N "Tiến trình tải" > /usr/local/znetnode/znetnode-linux.zip
        if [[ $? -ne 0 ]]; then
            echo -e "${red}Tải xuống znetnode thất bại, vui lòng đảm bảo máy chủ của bạn có thể tải xuống tệp tin từ GitHub${plain}"
            exit 1
        fi
    else
    last_version=$version_param
        url="https://github.com/${repo}/releases/download/${last_version}/znetnode-linux-${arch}.zip"
        curl -fsL "$url" | pv -s 30M -W -N "Tiến trình tải" > /usr/local/znetnode/znetnode-linux.zip
        if [[ $? -ne 0 ]]; then
            echo -e "${red}Tải xuống znetnode phiên bản $1 thất bại, vui lòng đảm bảo phiên bản này tồn tại${plain}"
            exit 1
        fi
    fi

    unzip znetnode-linux.zip
    rm znetnode-linux.zip -f
    chmod +x znetnode
    mkdir /etc/znetnode/ -p
    cp geoip.dat /etc/znetnode/
    cp geosite.dat /etc/znetnode/
    if [[ x"${release}" == x"alpine" ]]; then
        rm /etc/init.d/znetnode -f
        cat <<EOF > /etc/init.d/znetnode
#!/sbin/openrc-run

name="znetnode"
description="znetnode"

command="/usr/local/znetnode/znetnode"
command_args="server"
command_user="root"

pidfile="/run/znetnode.pid"
command_background="yes"

depend() {
        need net
}
EOF
        chmod +x /etc/init.d/znetnode
        rc-update add znetnode default
        echo -e "${green}znetnode ${last_version}${plain} đã cài đặt hoàn tất, đã thiết lập tự khởi động cùng hệ thống"
    else
        rm /etc/systemd/system/znetnode.service -f
        cat <<EOF > /etc/systemd/system/znetnode.service
[Unit]
Description=znetnode Service
After=network.target nss-lookup.target
Wants=network.target
StartLimitIntervalSec=0

[Service]
User=root
Group=root
Type=simple
LimitAS=infinity
LimitRSS=infinity
LimitCORE=infinity
LimitNOFILE=999999
WorkingDirectory=/usr/local/znetnode/
ExecStart=/usr/local/znetnode/znetnode server --config /etc/znetnode/config.json
Restart=always
RestartSec=3
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl stop znetnode
        systemctl enable znetnode
        echo -e "${green}znetnode ${last_version}${plain} đã cài đặt hoàn tất, đã thiết lập tự khởi động cùng hệ thống"
    fi

    if [[ ! -f /etc/znetnode/config.json ]]; then
        # Nếu các tham số đầy đủ được truyền qua CLI, cấu hình sẽ được tạo trực tiếp và bỏ qua tương tác
        if [[ -n "$API_HOST_ARG" && -n "$NODE_ID_ARG" && -n "$API_KEY_ARG" ]]; then
            generate_znetnode_config "$API_HOST_ARG" "$NODE_ID_ARG" "$API_KEY_ARG"
            echo -e "${green}Đã tạo tệp /etc/znetnode/config.json dựa trên các tham số được cung cấp${plain}"
            first_install=false
        else
            cp config.json /etc/znetnode/
            first_install=true
        fi
    else
        if [[ x"${release}" == x"alpine" ]]; then
            service znetnode start
        else
            systemctl start znetnode
        fi
        sleep 2
        check_status
        echo -e ""
        if [[ $? == 0 ]]; then
            echo -e "${green}znetnode khởi động lại thành công${plain}"
        else
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng dùng 'znetnode log' để xem chi tiết nhật ký lỗi${plain}"
        fi
        first_install=false
    fi


    curl -o /usr/bin/znetnode -Ls https://raw.githubusercontent.com/${repo}/main/script/znetnode.sh
    chmod +x /usr/bin/znetnode

    cd $cur_dir
    rm -f install.sh
    echo "------------------------------------------"
    echo -e "Cách sử dụng Script quản trị: "
    echo "------------------------------------------"
    echo "znetnode              - Hiển thị Menu quản trị (nhiều tính năng)"
    echo "znetnode start        - Khởi động znetnode"
    echo "znetnode stop         - Dừng znetnode"
    echo "znetnode restart      - Khởi động lại znetnode"
    echo "znetnode status       - Xem trạng thái znetnode"
    echo "znetnode enable       - Bật tự khởi động znetnode"
    echo "znetnode disable      - Tắt tự khởi động znetnode"
    echo "znetnode log          - Xem nhật ký (logs) znetnode"
    echo "znetnode generate     - Tạo tệp cấu hình znetnode"
    echo "znetnode add-node     - Thêm node vào VPS hiện tại"
    echo "znetnode nodes        - Liệt kê các node đã cấu hình"
    echo "znetnode update       - Cập nhật znetnode"
    echo "znetnode update x.x.x - Cập nhật znetnode phiên bản chỉ định"
    echo "znetnode install      - Cài đặt znetnode"
    echo "znetnode uninstall    - Gỡ cài đặt znetnode"
    echo "znetnode version      - Xem phiên bản znetnode"
    echo "znetnode warp         - Kiểm tra trạng thái WARP"
    echo "znetnode open_ports   - Mở toàn bộ cổng tường lửa"
    echo "------------------------------------------"

    if [[ $first_install == true ]]; then
        read -rp "Phát hiện đây là lần đầu tiên bạn cài đặt znetnode, bạn có muốn tự động tạo tệp cấu hình /etc/znetnode/config.json không? (y/n): " if_generate
        if [[ "$if_generate" =~ ^[Yy]$ ]]; then
            # Thu thập các tham số tương tác, cung cấp giá trị mặc định làm ví dụ
            read -rp "Địa chỉ API của Panel [Định dạng: https://example.com/]: " api_host
            api_host=${api_host:-https://example.com/}
            read -rp "ID của Node: " node_id
            node_id=${node_id:-1}
            read -rp "Mã bảo mật kết nối Node (Server Token): " api_key

            # Tạo cấu hình (ghi đè lên mẫu có thể đã được sao chép từ gói)
            generate_znetnode_config "$api_host" "$node_id" "$api_key"
        else
            echo "${green}Đã bỏ qua tự động tạo cấu hình. Để tạo sau này, bạn có thể chạy: znetnode generate${plain}"
        fi
    fi
}

parse_args "$@"
echo -e "${green}Bắt đầu cài đặt...${plain}"
install_base
install_znetnode "$VERSION_ARG"
