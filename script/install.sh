#!/bin/bash
set -o pipefail

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
plain='\033[0m'

cur_dir=$(pwd)
repo="${ZNETNODE_GITHUB_REPO:-trantuan668/znetnode}"
RELEASE_CONF="/etc/znetnode/release.conf"
RELEASE_BASE_URL=""
RELEASE_BASE_URL_ARG=""
# Optional default mirror baked in by tools/releaser (-default-base-url).
DEFAULT_RELEASE_BASE_URL=""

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
            --api-host|--node-id|--api-key|--release-base-url)
                if [[ $# -lt 2 ]]; then
                    echo "Thiếu giá trị cho tham số: $1" >&2
                    exit 1
                fi
                case "$1" in
                    --api-host) API_HOST_ARG="$2" ;;
                    --node-id) NODE_ID_ARG="$2" ;;
                    --api-key) API_KEY_ARG="$2" ;;
                    --release-base-url) RELEASE_BASE_URL_ARG="$2" ;;
                esac
                shift 2 ;;
            -h|--help)
                echo "Cách dùng: $0 [Phiên bản] [--api-host URL] [--node-id ID] [--api-key KEY] [--release-base-url URL]"
                echo "  --release-base-url URL  Dùng kho phát hành riêng (ví dụ https://releases.example.com/znetnode)"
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

validate_version() {
    local version="$1"
    [[ -n "$version" ]] || return 1
    [[ "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 1
    [[ "$version" != *..* ]] || return 1
    return 0
}

resolve_release_base_url() {
    local base=""
    if [[ -n "$RELEASE_BASE_URL_ARG" ]]; then
        base="$RELEASE_BASE_URL_ARG"
    elif [[ -n "${ZNETNODE_RELEASE_BASE_URL:-}" ]]; then
        base="$ZNETNODE_RELEASE_BASE_URL"
    elif [[ -f "$RELEASE_CONF" ]]; then
        base=$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\?ZNETNODE_RELEASE_BASE_URL=//p' "$RELEASE_CONF" | tail -n1 | tr -d '\r' | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
    elif [[ -n "$DEFAULT_RELEASE_BASE_URL" ]]; then
        base="$DEFAULT_RELEASE_BASE_URL"
    fi
    base="${base%/}"
    if [[ -n "$base" && ! "$base" =~ ^https?://[^[:space:]]+$ ]]; then
        echo -e "${red}URL kho phát hành không hợp lệ: ${base}. Cần URL http(s) đầy đủ.${plain}" >&2
        exit 1
    fi
    RELEASE_BASE_URL="$base"
}

write_release_conf() {
    [[ -z "$RELEASE_BASE_URL" ]] && return 0
    mkdir -p /etc/znetnode >/dev/null 2>&1
    local temp_file
    temp_file=$(mktemp /etc/znetnode/.release.conf.XXXXXX) || return 1
    umask 077
    printf 'ZNETNODE_RELEASE_BASE_URL="%s"\n' "$RELEASE_BASE_URL" > "$temp_file"
    chmod 600 "$temp_file" 2>/dev/null
    mv -f "$temp_file" "$RELEASE_CONF" || { rm -f "$temp_file"; return 1; }
}

compute_sha256() {
    local file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file" 2>/dev/null | awk '{print $NF}'
    else
        return 1
    fi
}

lookup_sha256_from_sums() {
    local sums_file="$1"
    local file_name="$2"
    awk -v name="$file_name" '
        {
            sub(/\r$/, "", $0)
            fname = $2
            sub(/^\*/, "", fname)
            if (fname == name) {
                print tolower($1)
                exit
            }
        }
    ' "$sums_file"
}

verify_sha256() {
    local file="$1"
    local expected="$2"
    local label="$3"
    local actual
    expected=$(printf '%s' "$expected" | tr 'A-F' 'a-f' | tr -d '\r\n ')
    if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
        echo -e "${red}Không có checksum SHA256 hợp lệ cho ${label}${plain}" >&2
        return 1
    fi
    if ! actual=$(compute_sha256 "$file"); then
        echo -e "${red}Không tìm thấy công cụ tính SHA256 (sha256sum/shasum/openssl)${plain}" >&2
        return 1
    fi
    actual=$(printf '%s' "$actual" | tr 'A-F' 'a-f' | tr -d '\r\n ')
    if [[ "$actual" != "$expected" ]]; then
        echo -e "${red}Xác minh SHA256 thất bại cho ${label}${plain}" >&2
        echo "Mong đợi: ${expected}" >&2
        echo "Thực tế:  ${actual}" >&2
        return 1
    fi
    echo -e "${green}Đã xác minh SHA256: ${label}${plain}"
    return 0
}

resolve_latest_version() {
    local version=""
    if [[ -n "$RELEASE_BASE_URL" ]]; then
        version=$(curl -fsSL --connect-timeout 15 --max-time 30 "${RELEASE_BASE_URL}/latest.txt" 2>/dev/null | tr -d '\r\n[:space:]')
    else
        local effective=""
        effective=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 15 --max-time 30 "https://github.com/${repo}/releases/latest" 2>/dev/null || true)
        version="${effective##*/}"
        if [[ -z "$version" || "$version" == "latest" ]]; then
            version=$(curl -fsSL --connect-timeout 15 --max-time 30 "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/' | head -n1)
        fi
    fi
    if ! validate_version "$version"; then
        echo -e "${red}Không xác định được phiên bản znetnode mới nhất từ kho phát hành đã cấu hình.${plain}" >&2
        return 1
    fi
    printf '%s' "$version"
}

download_artifact() {
    local version="$1"
    local dest_dir="$2"
    local zip_name="znetnode-linux-${arch}.zip"
    local zip_path="${dest_dir}/${zip_name}"
    local expected=""

    if [[ -n "$RELEASE_BASE_URL" ]]; then
        local base="${RELEASE_BASE_URL}/${version}"
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "${dest_dir}/SHA256SUMS" "${base}/SHA256SUMS"; then
            echo -e "${red}Không tải được ${base}/SHA256SUMS, hủy cài đặt an toàn.${plain}" >&2
            return 1
        fi
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 -o "$zip_path" "${base}/${zip_name}"; then
            echo -e "${red}Tải xuống ${zip_name} thất bại từ ${base}, hủy cài đặt an toàn.${plain}" >&2
            return 1
        fi
        expected=$(lookup_sha256_from_sums "${dest_dir}/SHA256SUMS" "$zip_name")
    else
        local zip_url="https://github.com/${repo}/releases/download/${version}/${zip_name}"
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "${dest_dir}/${zip_name}.sha256" "${zip_url}.sha256"; then
            if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "${dest_dir}/${zip_name}.dgst" "${zip_url}.dgst"; then
                echo -e "${red}Không tải được checksum của ${zip_name} (.sha256/.dgst). Bản phát hành cần có checksum; hãy dùng kho phát hành riêng hoặc tạo release đúng chuẩn.${plain}" >&2
                return 1
            fi
            expected=$(awk -F'=' '/^SHA(2-)?256[[:space:]]*=/{print $2; exit}' "${dest_dir}/${zip_name}.dgst" | tr -d '\r\n ')
        else
            expected=$(awk 'NR == 1 {print $1}' "${dest_dir}/${zip_name}.sha256" | tr -d '\r')
        fi
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 -o "$zip_path" "$zip_url"; then
            echo -e "${red}Tải xuống ${zip_name} thất bại từ GitHub (${zip_url}), hủy cài đặt an toàn.${plain}" >&2
            return 1
        fi
    fi

    if [[ -z "$expected" ]]; then
        echo -e "${red}Không tìm thấy checksum SHA256 cho ${zip_name}, hủy cài đặt an toàn.${plain}" >&2
        return 1
    fi
    verify_sha256 "$zip_path" "$expected" "$zip_name"
}

fetch_shell_script() {
    local name="$1"
    local dest="$2"
    if [[ -n "$RELEASE_BASE_URL" ]]; then
        local base="${RELEASE_BASE_URL}/scripts"
        local sums_file="${dest}.sums"
        local expected
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "$sums_file" "${base}/SHA256SUMS"; then
            echo -e "${red}Không tải được ${base}/SHA256SUMS${plain}" >&2
            return 1
        fi
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "$dest" "${base}/${name}"; then
            echo -e "${red}Không tải được ${base}/${name}${plain}" >&2
            return 1
        fi
        expected=$(lookup_sha256_from_sums "$sums_file" "$name")
        rm -f "$sums_file"
        if [[ -z "$expected" ]]; then
            echo -e "${red}Thiếu checksum SHA256 cho ${name}${plain}" >&2
            return 1
        fi
        verify_sha256 "$dest" "$expected" "$name"
    else
        local url="https://raw.githubusercontent.com/${repo}/main/script/${name}"
        if ! curl -fsSL --retry 3 --retry-delay 1 --connect-timeout 15 --max-time 60 -o "$dest" "$url"; then
            echo -e "${red}Không tải được ${url}${plain}" >&2
            return 1
        fi
    fi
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

stop_service() {
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode stop >/dev/null 2>&1 || true
    else
        systemctl stop znetnode >/dev/null 2>&1 || true
    fi
}

restart_service() {
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode restart >/dev/null 2>&1
    else
        systemctl restart znetnode >/dev/null 2>&1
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
        restart_service
        sleep 2
        check_status
        echo -e ""
        if [[ $? == 0 ]]; then
            echo -e "${green}znetnode khởi động lại thành công${plain}"
            return 0
        else
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng sử dụng lệnh 'znetnode log' để kiểm tra nhật ký lỗi${plain}"
            return 1
        fi
}

setup_service() {
    local version_label="$1"
    mkdir /etc/znetnode/ -p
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
        echo -e "${green}znetnode ${version_label}${plain} đã cài đặt hoàn tất, đã thiết lập tự khởi động cùng hệ thống"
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
        systemctl stop znetnode >/dev/null 2>&1 || true
        systemctl enable znetnode
        echo -e "${green}znetnode ${version_label}${plain} đã cài đặt hoàn tất, đã thiết lập tự khởi động cùng hệ thống"
    fi
}

restore_old_install() {
    local backup_dir="$1"
    if [[ -f "$backup_dir/znetnode" ]]; then
        cp -p "$backup_dir/znetnode" /usr/local/znetnode/znetnode
    fi
    local f
    for f in geoip.dat geosite.dat; do
        if [[ -f "$backup_dir/config/$f" ]]; then
            cp -p "$backup_dir/config/$f" "/etc/znetnode/$f"
        fi
        if [[ -f "$backup_dir/install/$f" ]]; then
            cp -p "$backup_dir/install/$f" "/usr/local/znetnode/$f"
        fi
    done
    restart_service
    sleep 2
    check_status
    return $?
}

install_znetnode() {
    local version_param="$1"
    local install_dir="/usr/local/znetnode"
    local config_dir="/etc/znetnode"
    local work_dir extract_dir backup_dir last_version
    local had_old_binary=false startup_failed=false

    work_dir=$(mktemp -d /tmp/znetnode-install.XXXXXX) || {
        echo -e "${red}Không tạo được thư mục tạm để cài đặt${plain}"
        exit 1
    }
    ZNETNODE_TMP_DIR="$work_dir"
    trap 'rm -rf "${ZNETNODE_TMP_DIR:-}"' EXIT

    if [[ -n "$version_param" ]]; then
        if ! validate_version "$version_param"; then
            echo -e "${red}Phiên bản không hợp lệ: ${version_param}${plain}"
            exit 1
        fi
        last_version="$version_param"
    else
        if ! last_version=$(resolve_latest_version); then
            echo -e "${red}Phát hiện phiên bản znetnode thất bại. Vui lòng kiểm tra kho phát hành hoặc chỉ định phiên bản cài đặt thủ công.${plain}"
            exit 1
        fi
        echo -e "${green}Phát hiện phiên bản mới nhất: ${last_version}, bắt đầu cài đặt...${plain}"
    fi

    if ! download_artifact "$last_version" "$work_dir"; then
        exit 1
    fi
    if ! fetch_shell_script "znetnode.sh" "$work_dir/znetnode.sh"; then
        echo -e "${red}Tải script quản trị znetnode thất bại, hủy cài đặt an toàn.${plain}"
        exit 1
    fi

    extract_dir="$work_dir/extract"
    mkdir -p "$extract_dir"
    if ! unzip -q "$work_dir/znetnode-linux-${arch}.zip" -d "$extract_dir"; then
        echo -e "${red}Giải nén gói znetnode thất bại, hủy cài đặt an toàn.${plain}"
        exit 1
    fi
    local required_file
    for required_file in znetnode geoip.dat geosite.dat; do
        if [[ ! -f "$extract_dir/$required_file" ]]; then
            echo -e "${red}Gói cài đặt thiếu ${required_file}, hủy cài đặt an toàn.${plain}"
            exit 1
        fi
    done

    backup_dir="$work_dir/backup"
    mkdir -p "$backup_dir/config" "$backup_dir/install" "$install_dir" "$config_dir"
    if [[ -f "$install_dir/znetnode" ]]; then
        cp -p "$install_dir/znetnode" "$backup_dir/znetnode" || {
            echo -e "${red}Không thể sao lưu binary hiện tại, hủy cập nhật.${plain}"
            exit 1
        }
        had_old_binary=true
    fi
    local f
    for f in geoip.dat geosite.dat; do
        if [[ -f "$config_dir/$f" ]]; then
            cp -p "$config_dir/$f" "$backup_dir/config/$f" || {
                echo -e "${red}Không thể sao lưu ${f}, hủy cập nhật.${plain}"
                exit 1
            }
        fi
        if [[ -f "$install_dir/$f" ]]; then
            cp -p "$install_dir/$f" "$backup_dir/install/$f" || {
                echo -e "${red}Không thể sao lưu ${f}, hủy cập nhật.${plain}"
                exit 1
            }
        fi
    done

    # Chuẩn bị file mới trong thư mục tạm cạnh đích trước khi dừng dịch vụ.
    cp "$extract_dir/znetnode" "$install_dir/znetnode.new" && chmod 0755 "$install_dir/znetnode.new" || {
        echo -e "${red}Không thể chuẩn bị binary mới${plain}"
        exit 1
    }
    cp "$extract_dir/geoip.dat" "$config_dir/geoip.dat.new" && chmod 0644 "$config_dir/geoip.dat.new" || {
        echo -e "${red}Không thể chuẩn bị geoip.dat mới${plain}"
        rm -f "$install_dir/znetnode.new"
        exit 1
    }
    cp "$extract_dir/geosite.dat" "$config_dir/geosite.dat.new" && chmod 0644 "$config_dir/geosite.dat.new" || {
        echo -e "${red}Không thể chuẩn bị geosite.dat mới${plain}"
        rm -f "$install_dir/znetnode.new" "$config_dir/geoip.dat.new"
        exit 1
    }
    cp "$extract_dir/geoip.dat" "$install_dir/geoip.dat.new" && chmod 0644 "$install_dir/geoip.dat.new" || {
        echo -e "${red}Không thể chuẩn bị geoip.dat mới${plain}"
        rm -f "$install_dir/znetnode.new" "$config_dir/geoip.dat.new" "$config_dir/geosite.dat.new"
        exit 1
    }
    cp "$extract_dir/geosite.dat" "$install_dir/geosite.dat.new" && chmod 0644 "$install_dir/geosite.dat.new" || {
        echo -e "${red}Không thể chuẩn bị geosite.dat mới${plain}"
        rm -f "$install_dir/znetnode.new" "$config_dir/geoip.dat.new" "$config_dir/geosite.dat.new" "$install_dir/geoip.dat.new"
        exit 1
    }
    cp "$work_dir/znetnode.sh" "/usr/bin/znetnode.new" && chmod 0755 "/usr/bin/znetnode.new" || {
        echo -e "${red}Không thể chuẩn bị script quản trị mới${plain}"
        rm -f "$install_dir/znetnode.new" "$config_dir/geoip.dat.new" "$config_dir/geosite.dat.new" "$install_dir/geoip.dat.new" "$install_dir/geosite.dat.new"
        exit 1
    }

    stop_service
    if ! mv -f "$install_dir/znetnode.new" "$install_dir/znetnode"; then
        echo -e "${red}Không thể thay thế binary znetnode${plain}"
        if [[ "$had_old_binary" == true ]]; then restore_old_install "$backup_dir" || true; fi
        exit 1
    fi
    mv -f "$install_dir/geoip.dat.new" "$install_dir/geoip.dat" || true
    mv -f "$install_dir/geosite.dat.new" "$install_dir/geosite.dat" || true
    mv -f "$config_dir/geoip.dat.new" "$config_dir/geoip.dat" || true
    mv -f "$config_dir/geosite.dat.new" "$config_dir/geosite.dat" || true
    mv -f "/usr/bin/znetnode.new" "/usr/bin/znetnode"

    setup_service "$last_version"

    if [[ ! -f "$config_dir/config.json" ]]; then
        # Nếu các tham số đầy đủ được truyền qua CLI, cấu hình sẽ được tạo trực tiếp và bỏ qua tương tác
        if [[ -n "$API_HOST_ARG" && -n "$NODE_ID_ARG" && -n "$API_KEY_ARG" ]]; then
            if ! generate_znetnode_config "$API_HOST_ARG" "$NODE_ID_ARG" "$API_KEY_ARG"; then
                startup_failed=true
            fi
            echo -e "${green}Đã tạo tệp /etc/znetnode/config.json dựa trên các tham số được cung cấp${plain}"
            first_install=false
        else
            if [[ -f "$extract_dir/config.json" ]]; then
                cp "$extract_dir/config.json" "$config_dir/config.json"
                chmod 600 "$config_dir/config.json"
            fi
            first_install=true
        fi
    else
        if [[ x"${release}" == x"alpine" ]]; then
            service znetnode start >/dev/null 2>&1
        else
            systemctl start znetnode >/dev/null 2>&1
        fi
        sleep 2
        check_status
        echo -e ""
        if [[ $? == 0 ]]; then
            echo -e "${green}znetnode khởi động lại thành công${plain}"
        else
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng dùng 'znetnode log' để xem chi tiết nhật ký lỗi${plain}"
            startup_failed=true
        fi
        first_install=false
    fi

    if [[ "$startup_failed" == true ]]; then
        if [[ "$had_old_binary" == true ]]; then
            echo -e "${yellow}Đang phục hồi bản znetnode trước đó...${plain}"
            if restore_old_install "$backup_dir"; then
                echo -e "${green}Đã phục hồi bản cũ và khởi động lại thành công.${plain}"
            else
                echo -e "${red}Không thể khởi động lại bản cũ, vui lòng kiểm tra 'znetnode log'.${plain}"
            fi
        fi
        exit 1
    fi

    write_release_conf || true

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
            read -rsp "Mã bảo mật kết nối Node (Server Token): " api_key
            echo ""

            # Tạo cấu hình (ghi đè lên mẫu có thể đã được sao chép từ gói)
            generate_znetnode_config "$api_host" "$node_id" "$api_key" || true
        else
            echo "${green}Đã bỏ qua tự động tạo cấu hình. Để tạo sau này, bạn có thể chạy: znetnode generate${plain}"
        fi
    fi
}

parse_args "$@"
resolve_release_base_url
echo -e "${green}Bắt đầu cài đặt...${plain}"
install_base
install_znetnode "$VERSION_ARG"
