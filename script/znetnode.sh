#!/bin/bash

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
plain='\033[0m'

cur_dir=$(pwd)
repo="${ZNETNODE_GITHUB_REPO:-trantuan668/znetnode}"
RELEASE_CONF="/etc/znetnode/release.conf"
RELEASE_BASE_URL=""
RELEASE_BASE_URL_RESOLVED=false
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

confirm() {
    if [[ $# -gt 1 ]]; then
        echo && read -rp "$1 [Mặc định $2]: " temp
        if [[ x"${temp}" == x"" ]]; then
            temp=$2
        fi
    else
        read -rp "$1 [y/n]: " temp
    fi
    if [[ x"${temp}" == x"y" || x"${temp}" == x"Y" ]]; then
        return 0
    else
        return 1
    fi
}

confirm_restart() {
    confirm "Bạn có muốn khởi động lại znetnode không?" "y"
    if [[ $? == 0 ]]; then
        restart
    else
        show_menu
    fi
}

before_show_menu() {
    echo && echo -n -e "${yellow}Nhấn Enter để quay lại menu chính: ${plain}" && read temp
    show_menu
}

resolve_release_base_url() {
    if [[ "$RELEASE_BASE_URL_RESOLVED" == true ]]; then
        return 0
    fi
    local base=""
    if [[ -n "${ZNETNODE_RELEASE_BASE_URL:-}" ]]; then
        base="$ZNETNODE_RELEASE_BASE_URL"
    elif [[ -f "$RELEASE_CONF" ]]; then
        base=$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\?ZNETNODE_RELEASE_BASE_URL=//p' "$RELEASE_CONF" | tail -n1 | tr -d '\r' | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")
    elif [[ -n "$DEFAULT_RELEASE_BASE_URL" ]]; then
        base="$DEFAULT_RELEASE_BASE_URL"
    fi
    base="${base%/}"
    if [[ -n "$base" && ! "$base" =~ ^https?://[^[:space:]]+$ ]]; then
        echo -e "${red}URL kho phát hành không hợp lệ: ${base}. Cần URL http(s) đầy đủ.${plain}" >&2
        return 1
    fi
    RELEASE_BASE_URL="$base"
    RELEASE_BASE_URL_RESOLVED=true
    return 0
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
        return 1
    fi
    return 0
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

run_install_script() {
    if ! resolve_release_base_url; then
        return 1
    fi
    local tmp status
    tmp=$(mktemp /tmp/znetnode-install-script.XXXXXX) || return 1
    if ! fetch_shell_script "install.sh" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    bash "$tmp" "$@"
    status=$?
    rm -f "$tmp"
    return $status
}

install() {
    run_install_script
    if [[ $? == 0 ]]; then
        if [[ $# == 0 ]]; then
            start
        else
            start 0
        fi
    fi
}

update() {
    local version=""
    if [[ $# == 0 ]]; then
        echo && echo -n -e "Nhập phiên bản chỉ định (mặc định là mới nhất): " && read version
    else
        version=$2
    fi
    if [[ -n "$version" ]]; then
        run_install_script "$version"
    else
        run_install_script
    fi
    if [[ $? == 0 ]]; then
        echo -e "${green}Cập nhật hoàn tất, đã tự động khởi động lại znetnode, vui lòng dùng lệnh 'znetnode log' để xem nhật ký hoạt động${plain}"
        exit
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

config() {
    echo "znetnode sẽ tự động thử khởi động lại sau khi sửa đổi cấu hình"
    nano /etc/znetnode/config.json
    sleep 2
    restart
    check_status
    case $? in
        0)
            echo -e "Trạng thái znetnode: ${green}Đang chạy${plain}"
            ;;
        1)
            echo -e "Phát hiện bạn chưa khởi động znetnode hoặc khởi động lại thất bại, bạn có muốn xem logs không? [Y/n]" && echo
            read -e -rp "(Mặc định: y):" yn
            [[ -z ${yn} ]] && yn="y"
            if [[ ${yn} == [Yy] ]]; then
               show_log
            fi
            ;;
        2)
            echo -e "Trạng thái znetnode: ${red}Chưa cài đặt${plain}"
    esac
}

uninstall() {
    confirm "Bạn có chắc chắn muốn gỡ cài đặt znetnode không?" "n"
    if [[ $? != 0 ]]; then
        if [[ $# == 0 ]]; then
            show_menu
        fi
        return 0
    fi
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode stop
        rc-update del znetnode
        rm /etc/init.d/znetnode -f
    else
        systemctl stop znetnode
        systemctl disable znetnode
        rm /etc/systemd/system/znetnode.service -f
        systemctl daemon-reload
        systemctl reset-failed
    fi
    rm /etc/znetnode/ -rf
    rm /usr/local/znetnode/ -rf

    echo ""
    echo -e "Gỡ cài đặt thành công, nếu muốn xóa script này, vui lòng thoát script rồi chạy lệnh ${green}rm /usr/bin/znetnode -f${plain} để xóa"
    echo ""

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

start() {
    check_status
    if [[ $? == 0 ]]; then
        echo ""
        echo -e "${green}znetnode đã chạy, không cần khởi động lại, nếu muốn khởi động lại vui lòng chọn chức năng khởi động lại${plain}"
    else
        if [[ x"${release}" == x"alpine" ]]; then
            service znetnode start
        else
            systemctl start znetnode
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            echo -e "${green}znetnode đã khởi động thành công, vui lòng dùng 'znetnode log' để xem nhật ký hoạt động${plain}"
        else
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng dùng 'znetnode log' để kiểm tra lỗi sau${plain}"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

stop() {
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode stop
    else
        systemctl stop znetnode
    fi
    sleep 2
    check_status
    if [[ $? == 1 ]]; then
        echo -e "${green}znetnode đã dừng thành công${plain}"
    else
        echo -e "${red}znetnode dừng thất bại, có thể do thời gian dừng vượt quá 2 giây, vui lòng kiểm tra lại logs sau${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart() {
    local restart_status
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode restart
    else
        systemctl restart znetnode
    fi
    sleep 2
    check_status
    restart_status=$?
    if [[ $restart_status == 0 ]]; then
        echo -e "${green}znetnode khởi động lại thành công, vui lòng dùng 'znetnode log' để xem nhật ký hoạt động${plain}"
    else
        echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng dùng 'znetnode log' để kiểm tra lỗi${plain}"
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
    return $restart_status
}

status() {
    if [[ x"${release}" == x"alpine" ]]; then
        service znetnode status
    else
        systemctl status znetnode --no-pager -l
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

enable() {
    if [[ x"${release}" == x"alpine" ]]; then
        rc-update add znetnode
    else
        systemctl enable znetnode
    fi
    if [[ $? == 0 ]]; then
        echo -e "${green}znetnode đã thiết lập tự khởi động cùng hệ thống thành công${plain}"
    else
        echo -e "${red}znetnode thiết lập tự khởi động cùng hệ thống thất bại${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

disable() {
    if [[ x"${release}" == x"alpine" ]]; then
        rc-update del znetnode
    else
        systemctl disable znetnode
    fi
    if [[ $? == 0 ]]; then
        echo -e "${green}znetnode đã hủy tự khởi động cùng hệ thống thành công${plain}"
    else
        echo -e "${red}znetnode hủy tự khởi động cùng hệ thống thất bại${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

show_log() {
    if [[ x"${release}" == x"alpine" ]]; then
        echo -e "${red}Hệ thống Alpine tạm thời chưa hỗ trợ xem logs${plain}\n" && exit 1
    else
        journalctl -u znetnode.service -e --no-pager -f
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

json_value_from_file() {
    local file="$1"
    local key="$2"
    if command -v jq >/dev/null 2>&1; then
        jq -r "$key // empty" "$file" 2>/dev/null
    else
        local simple_key
        simple_key=$(echo "$key" | sed -E 's/^\.Nodes\[0\]\.//;s/^\.//')
        grep -m1 "\"${simple_key}\"" "$file" 2>/dev/null | sed -E 's/.*"'"${simple_key}"'"[[:space:]]*:[[:space:]]*"?([^",}]*)"?.*/\1/'
    fi
}

json_value_from_text() {
    local json="$1"
    local key="$2"
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json" | jq -r "$key // empty" 2>/dev/null
    else
        local simple_key
        simple_key=$(echo "$key" | sed -E 's/^\.warp_settings\.//;s/^\.//')
        local compact
        compact=$(printf '%s' "$json" | tr -d '\n')
        if echo "$compact" | grep -q "\"${simple_key}\""; then
            echo "$compact" | sed -E 's/.*"'"${simple_key}"'"[[:space:]]*:[[:space:]]*"?([^",}]*)"?.*/\1/'
        fi
    fi
}

json_bool_from_text() {
    local json="$1"
    local key="$2"
    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json" | jq -r "($key // false) as \$v | if (\$v == true or \$v == 1 or \$v == \"1\" or \$v == \"true\") then \"true\" else \"false\" end" 2>/dev/null
    else
        local compact
        compact=$(printf '%s' "$json" | tr -d '\n ')
        if echo "$compact" | grep -Eq '"warp_settings":\{[^}]*"enable":(true|1|"1"|"true")'; then
            echo "true"
        else
            echo "false"
        fi
    fi
}

print_warp_sidecar_status() {
    local node_id="$1"
    local sidecar_files=(/etc/znetnode/warp/*-znetnode-${node_id}.json)
    if [[ -e "${sidecar_files[0]}" ]]; then
        local sidecar="${sidecar_files[0]}"
        echo -e "Sidecar: ${green}Có${plain}"
        echo "Sidecar path: ${sidecar}"
        if command -v stat >/dev/null 2>&1; then
            echo "Sidecar updated: $(stat -c '%y' "$sidecar" 2>/dev/null | cut -d '.' -f1)"
        fi
        local endpoint addresses
        endpoint=$(json_value_from_file "$sidecar" '.endpoint')
        if command -v jq >/dev/null 2>&1; then
            addresses=$(jq -r '.addresses // [] | join(",")' "$sidecar" 2>/dev/null)
        else
            addresses=$(grep -m1 '"addresses"' "$sidecar" 2>/dev/null | sed -E 's/.*\[([^]]*)\].*/\1/' | tr -d '" ')
        fi
        [[ -n "$endpoint" ]] && echo "Sidecar endpoint: ${endpoint}"
        [[ -n "$addresses" ]] && echo "Sidecar addresses: ${addresses}"
    else
        echo -e "Sidecar: ${yellow}Chưa có${plain}"
    fi
}

print_warp_logs() {
    echo ""
    echo "Log WARP gần nhất:"
    if [[ x"${release}" == x"alpine" ]]; then
        echo -e "${yellow}Alpine chưa hỗ trợ journalctl trong script này, vui lòng xem log service thủ công.${plain}"
        return
    fi
    if ! command -v journalctl >/dev/null 2>&1; then
        echo -e "${yellow}Không tìm thấy journalctl.${plain}"
        return
    fi
    local logs
    logs=$(journalctl -u znetnode.service -n 200 --no-pager 2>/dev/null | grep -iE 'warp|wireguard' | tail -n 30)
    if [[ -n "$logs" ]]; then
        echo "$logs"
    else
        echo -e "${yellow}Không thấy log WARP/WireGuard trong 200 dòng gần nhất.${plain}"
    fi
}

check_cloudflare_warp_api() {
    if ! command -v curl >/dev/null 2>&1; then
        echo -e "Cloudflare API: ${yellow}Bỏ qua vì chưa cài curl${plain}"
        return
    fi
    local http_code
    http_code=$(curl -sS --connect-timeout 5 --max-time 10 -o /dev/null -w "%{http_code}" https://api.cloudflareclient.com/ 2>/dev/null)
    if [[ "$http_code" != "000" && -n "$http_code" ]]; then
        echo -e "Cloudflare API: ${green}Kết nối được${plain} (HTTP ${http_code})"
    else
        echo -e "Cloudflare API: ${red}Không kết nối được${plain}"
    fi
}

print_panel_warp_status() {
    local api_host="$1"
    local node_id="$2"
    local api_key="$3"

    if ! command -v curl >/dev/null 2>&1; then
        echo -e "Panel WARP: ${yellow}Không kiểm tra được vì chưa cài curl${plain}"
        return
    fi
    local url body enabled mode fail_policy mtu endpoint
    url="${api_host%/}/api/v3/server/config?node_type=zicnode&node_id=${node_id}&token=${api_key}"
    body=$(curl -fsS --connect-timeout 8 --max-time 15 "$url" 2>/dev/null)
    if [[ -z "$body" ]]; then
        echo -e "Panel WARP: ${yellow}Không lấy được config từ panel${plain}"
        return
    fi
    enabled=$(json_bool_from_text "$body" '.warp_settings.enable')
    if [[ "$enabled" == "true" ]]; then
        echo -e "Panel WARP: ${green}Bật${plain}"
        mode=$(json_value_from_text "$body" '.warp_settings.mode')
        fail_policy=$(json_value_from_text "$body" '.warp_settings.fail_policy')
        mtu=$(json_value_from_text "$body" '.warp_settings.mtu')
        endpoint=$(json_value_from_text "$body" '.warp_settings.endpoint')
        [[ -n "$mode" ]] && echo "Mode: ${mode}"
        [[ -n "$fail_policy" ]] && echo "Fail Policy: ${fail_policy}"
        [[ -n "$mtu" ]] && echo "MTU: ${mtu}"
        [[ -n "$endpoint" ]] && echo "Endpoint: ${endpoint}"
    else
        echo -e "Panel WARP: ${yellow}Tắt hoặc chưa cấu hình${plain}"
        echo "Ghi chú: WARP được bật/tắt trong ZicBoard, không chỉnh tại VPS."
    fi
}

warp_status_for_node() {
    local api_host="$1"
    local node_id="$2"
    local api_key="$3"

    echo "------------------------------------------"
    echo "Node ID: ${node_id}"
    echo "Panel: ${api_host}"
    print_panel_warp_status "$api_host" "$node_id" "$api_key"
    print_warp_sidecar_status "$node_id"
}

warp_status() {
    check_status
    case $? in
        0)
            echo -e "Trạng thái znetnode: ${green}Đang chạy${plain}"
            ;;
        1)
            echo -e "Trạng thái znetnode: ${yellow}Không chạy${plain}"
            ;;
        2)
            echo -e "Trạng thái znetnode: ${red}Chưa cài đặt${plain}"
            if [[ $# == 0 ]]; then
                before_show_menu
            fi
            return
            ;;
    esac

    local config_file="/etc/znetnode/config.json"
    if [[ ! -f "$config_file" ]]; then
        echo -e "${red}Không tìm thấy ${config_file}${plain}"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return
    fi

    if command -v jq >/dev/null 2>&1; then
        local node_count i api_host node_id api_key
        node_count=$(jq '.Nodes | length' "$config_file" 2>/dev/null)
        [[ -z "$node_count" || "$node_count" == "null" ]] && node_count=0
        if [[ "$node_count" -eq 0 ]]; then
            echo -e "${red}Không tìm thấy Nodes[] trong ${config_file}${plain}"
        fi
        for ((i=0; i<node_count; i++)); do
            api_host=$(jq -r ".Nodes[$i].ApiHost // empty" "$config_file" 2>/dev/null)
            node_id=$(jq -r ".Nodes[$i].NodeID // empty" "$config_file" 2>/dev/null)
            api_key=$(jq -r ".Nodes[$i].ApiKey // empty" "$config_file" 2>/dev/null)
            if [[ -n "$api_host" && -n "$node_id" && -n "$api_key" ]]; then
                warp_status_for_node "$api_host" "$node_id" "$api_key"
            else
                echo -e "${yellow}Bỏ qua node index ${i} vì thiếu ApiHost/NodeID/ApiKey.${plain}"
            fi
        done
    else
        local api_host node_id api_key
        api_host=$(json_value_from_file "$config_file" '.Nodes[0].ApiHost')
        node_id=$(json_value_from_file "$config_file" '.Nodes[0].NodeID')
        api_key=$(json_value_from_file "$config_file" '.Nodes[0].ApiKey')
        if [[ -n "$api_host" && -n "$node_id" && -n "$api_key" ]]; then
            warp_status_for_node "$api_host" "$node_id" "$api_key"
        else
            echo -e "${red}Không đọc được cấu hình node đầu tiên. Cài jq để kiểm tra JSON chính xác hơn.${plain}"
        fi
    fi

    echo "------------------------------------------"
    check_cloudflare_warp_api
    print_warp_logs

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

update_shell() {
    if ! resolve_release_base_url; then
        before_show_menu
        return 1
    fi
    local tmp target_tmp
    tmp=$(mktemp /tmp/znetnode-shell.XXXXXX) || return 1
    if ! fetch_shell_script "znetnode.sh" "$tmp"; then
        rm -f "$tmp"
        echo ""
        echo -e "${red}Tải xuống script thất bại, vui lòng kiểm tra kết nối tới kho phát hành${plain}"
        before_show_menu
        return 1
    fi
    target_tmp="/usr/bin/.znetnode.new.$$"
    if ! cp "$tmp" "$target_tmp" || ! chmod +x "$target_tmp" || ! mv -f "$target_tmp" /usr/bin/znetnode; then
        rm -f "$tmp" "$target_tmp"
        echo -e "${red}Không thể thay thế /usr/bin/znetnode${plain}"
        before_show_menu
        return 1
    fi
    rm -f "$tmp"
    echo -e "${green}Nâng cấp script thành công, vui lòng chạy lại script${plain}" && exit 0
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

check_enabled() {
    if [[ x"${release}" == x"alpine" ]]; then
        temp=$(rc-update show | grep znetnode)
        if [[ x"${temp}" == x"" ]]; then
            return 1
        else
            return 0
        fi
    else
        temp=$(systemctl is-enabled znetnode)
        if [[ x"${temp}" == x"enabled" ]]; then
            return 0
        else
            return 1;
        fi
    fi
}

check_uninstall() {
    check_status
    if [[ $? != 2 ]]; then
        echo ""
        echo -e "${red}znetnode đã được cài đặt, vui lòng không cài đặt lại${plain}"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

check_install() {
    check_status
    if [[ $? == 2 ]]; then
        echo ""
        echo -e "${red}Vui lòng cài đặt znetnode trước${plain}"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

show_status() {
    check_status
    case $? in
        0)
            echo -e "Trạng thái znetnode: ${green}Đang chạy${plain}"
            show_enable_status
            ;;
        1)
            echo -e "Trạng thái znetnode: ${yellow}Không chạy${plain}"
            show_enable_status
            ;;
        2)
            echo -e "Trạng thái znetnode: ${red}Chưa cài đặt${plain}"
    esac
}

show_enable_status() {
    check_enabled
    if [[ $? == 0 ]]; then
        echo -e "Tự khởi động cùng hệ thống: ${green}Có${plain}"
    else
        echo -e "Tự khởi động cùng hệ thống: ${red}Không${plain}"
    fi
}

show_znetnode_version() {
    echo -n "Phiên bản znetnode: "
    /usr/local/znetnode/znetnode version
    echo ""
    if [[ $# == 0 ]]; then
        before_show_menu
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
            echo -e "${red}znetnode có thể đã khởi động thất bại, vui lòng dùng 'znetnode log' để kiểm tra lỗi${plain}"
        fi
}


generate_config_file() {
    # Thu thập các tham số tương tác, cung cấp giá trị mặc định làm ví dụ
    read -rp "Địa chỉ API của Panel [Định dạng: https://example.com/]: " api_host
    api_host=${api_host:-https://example.com/}
    read -rp "ID của Node: " node_id
    node_id=${node_id:-1}
    read -rp "Mã bảo mật kết nối Node (Server Token): " api_key

    # Tạo cấu hình (ghi đè lên mẫu có thể đã được sao chép từ gói)
    generate_znetnode_config "$api_host" "$node_id" "$api_key"
}

list_nodes() {
    local config_file="${ZNETNODE_CONFIG_FILE:-/etc/znetnode/config.json}"

    if ! command -v jq >/dev/null 2>&1; then
        echo -e "${red}Không tìm thấy jq. Hãy chạy 'znetnode update' để cài dependency còn thiếu.${plain}"
        return 1
    fi
    if ! jq -e '(.Nodes | type) == "array"' "$config_file" >/dev/null 2>&1; then
        echo -e "${red}Cấu hình ${config_file} không hợp lệ hoặc không có Nodes[].${plain}"
        return 1
    fi

    jq -r '
        .Nodes | to_entries[] |
        "\(.key + 1). Panel: \(.value.ApiHost) | NodeID: \(.value.NodeID) | ApiKey: \(
            (.value.ApiKey // "") |
            if length <= 8 then "****" else .[0:4] + "****" + .[-4:] end
        )"
    ' "$config_file"
}

add_node() {
    local config_file="${ZNETNODE_CONFIG_FILE:-/etc/znetnode/config.json}"
    local backup_file="${config_file}.bak"
    local api_host node_id api_key response temp_file

    if ! command -v jq >/dev/null 2>&1; then
        echo -e "${red}Không tìm thấy jq. Hãy chạy 'znetnode update' để cài dependency còn thiếu.${plain}"
        return 1
    fi
    if ! jq -e '(.Nodes | type) == "array"' "$config_file" >/dev/null 2>&1; then
        echo -e "${red}Cấu hình ${config_file} không hợp lệ hoặc không có Nodes[].${plain}"
        return 1
    fi

    read -rp "Địa chỉ API của Panel [Định dạng: https://example.com/]: " api_host
    if [[ ! "$api_host" =~ ^https?://[^[:space:]]+$ ]]; then
        echo -e "${red}ApiHost không hợp lệ.${plain}"
        return 1
    fi
    while [[ "$api_host" == */ ]]; do
        api_host="${api_host%/}"
    done
    api_host="${api_host}/"

    read -rp "ID của Node: " node_id
    if [[ ! "$node_id" =~ ^[1-9][0-9]*$ ]]; then
        echo -e "${red}NodeID phải là số nguyên dương.${plain}"
        return 1
    fi

    read -rsp "Mã bảo mật kết nối Node (Server Token): " api_key
    echo ""
    if [[ -z "$api_key" ]]; then
        echo -e "${red}ApiKey không được để trống.${plain}"
        return 1
    fi

    if jq -e --arg api_host "${api_host%/}" --argjson node_id "$node_id" '
        any(.Nodes[]?;
            (((.ApiHost // "") | sub("/+$"; "")) == $api_host) and
            (((.NodeID | tonumber?) // -1) == $node_id)
        )
    ' "$config_file" >/dev/null; then
        echo -e "${yellow}Node ${api_host} - ${node_id} đã tồn tại, cấu hình không thay đổi.${plain}"
        return 1
    fi

    response=$(printf '%s' "$api_key" | curl -fsS --connect-timeout 8 --max-time 20 \
        --get "${api_host%/}/api/v3/server/config" \
        --data-urlencode "node_type=zicnode" \
        --data-urlencode "node_id=${node_id}" \
        --data-urlencode "token@-" 2>/dev/null)
    if ! printf '%s' "$response" | jq -e '
        .base_config.panel == "zicboard" and
        .base_config.node_type == "zicnode" and
        (.protocol | type == "string")
    ' >/dev/null 2>&1; then
        echo -e "${red}Không xác thực được node với ZicBoard, cấu hình không thay đổi.${plain}"
        return 1
    fi

    umask 077
    temp_file=$(mktemp "${config_file}.tmp.XXXXXX") || return 1
    if ! jq --arg api_host "$api_host" --argjson node_id "$node_id" --arg api_key "$api_key" '
        .Nodes += [{
            "ApiHost": $api_host,
            "NodeID": $node_id,
            "ApiKey": $api_key,
            "Timeout": 15
        }]
    ' "$config_file" > "$temp_file"; then
        rm -f "$temp_file"
        echo -e "${red}Không thể tạo cấu hình mới.${plain}"
        return 1
    fi
    if ! cp -p "$config_file" "$backup_file" || ! mv "$temp_file" "$config_file"; then
        rm -f "$temp_file"
        echo -e "${red}Không thể cập nhật cấu hình; tệp hiện tại được giữ nguyên.${plain}"
        return 1
    fi

    if restart 0; then
        echo -e "${green}Đã thêm NodeID ${node_id}. Bản sao lưu: ${backup_file}${plain}"
        return 0
    fi

    echo -e "${yellow}Khởi động thất bại, đang phục hồi cấu hình cũ...${plain}"
    if cp -p "$backup_file" "$config_file" && restart 0; then
        echo -e "${green}Đã phục hồi cấu hình cũ thành công.${plain}"
    else
        echo -e "${red}Không thể tự phục hồi. Hãy kiểm tra ${backup_file} và logs ngay.${plain}"
    fi
    return 1
}

# Mở cổng tường lửa
open_ports() {
    systemctl stop firewalld.service 2>/dev/null
    systemctl disable firewalld.service 2>/dev/null
    setenforce 0 2>/dev/null
    ufw disable 2>/dev/null
    iptables -P INPUT ACCEPT 2>/dev/null
    iptables -P FORWARD ACCEPT 2>/dev/null
    iptables -P OUTPUT ACCEPT 2>/dev/null
    iptables -t nat -F 2>/dev/null
    iptables -t mangle -F 2>/dev/null
    iptables -F 2>/dev/null
    iptables -X 2>/dev/null
    netfilter-persistent save 2>/dev/null
    echo -e "${green}Đã mở tất cả các cổng tường lửa thành công!${plain}"
}

show_usage() {
    echo "Cách sử dụng Script quản trị znetnode: "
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
    echo "znetnode update x.x.x - Cài đặt znetnode phiên bản chỉ định"
    echo "znetnode install      - Cài đặt znetnode"
    echo "znetnode uninstall    - Gỡ cài đặt znetnode"
    echo "znetnode version      - Xem phiên bản znetnode"
    echo "znetnode warp         - Kiểm tra trạng thái WARP"
    echo "znetnode warp_status  - Kiểm tra trạng thái WARP"
    echo "znetnode open_ports   - Mở toàn bộ cổng tường lửa (tương đương mục 14 trong menu)"
    echo "------------------------------------------"
}

show_menu() {
    echo -e "
  ${green}Script quản trị đầu cuối ZNetNode,${plain} ${red}không áp dụng cho docker${plain}
--- https://github.com/trantuan668/znetnode ---
  ${green}0.${plain} Sửa đổi cấu hình (config.json)
——————————————
  ${green}1.${plain} Cài đặt znetnode
  ${green}2.${plain} Cập nhật znetnode
  ${green}3.${plain} Gỡ cài đặt znetnode
——————————————
  ${green}4.${plain} Khởi động znetnode
  ${green}5.${plain} Dừng znetnode
  ${green}6.${plain} Khởi động lại znetnode
  ${green}7.${plain} Xem trạng thái znetnode
  ${green}8.${plain} Xem nhật ký (logs) znetnode
——————————————
  ${green}9.${plain} Bật tự khởi động znetnode cùng hệ thống
  ${green}10.${plain} Tắt tự khởi động znetnode cùng hệ thống
——————————————
  ${green}11.${plain} Xem phiên bản znetnode
  ${green}12.${plain} Nâng cấp script bảo trì znetnode
  ${green}13.${plain} Tạo tệp cấu hình znetnode
  ${green}14.${plain} Mở tất cả các cổng mạng của VPS
  ${green}15.${plain} Kiểm tra trạng thái WARP
  ${green}16.${plain} Thoát script
 "
    show_status
    echo && read -rp "Vui lòng chọn [0-16]: " num

    case "${num}" in
        0) config ;;
        1) check_uninstall && install ;;
        2) check_install && update ;;
        3) check_install && uninstall ;;
        4) check_install && start ;;
        5) check_install && stop ;;
        6) check_install && restart ;;
        7) check_install && status ;;
        8) check_install && show_log ;;
        9) check_install && enable ;;
        10) check_install && disable ;;
        11) check_install && show_znetnode_version ;;
        12) update_shell ;;
        13) generate_config_file ;;
        14) open_ports ;;
        15) check_install && warp_status ;;
        16) exit ;;
        *) echo -e "${red}Vui lòng nhập số chính xác [0-16]${plain}" ;;
    esac
}


if [[ $# -gt 0 ]]; then
    case $1 in
        "start") check_install 0 && start 0 ;;
        "stop") check_install 0 && stop 0 ;;
        "restart") check_install 0 && restart 0 ;;
        "status") check_install 0 && status 0 ;;
        "enable") check_install 0 && enable 0 ;;
        "disable") check_install 0 && disable 0 ;;
        "log") check_install 0 && show_log 0 ;;
        "update") check_install 0 && update 0 $2 ;;
        "config") config $* ;;
        "generate") generate_config_file ;;
        "add-node") check_install 0 && add_node ;;
        "nodes") check_install 0 && list_nodes ;;
        "install") check_uninstall 0 && install 0 ;;
        "uninstall") check_install 0 && uninstall 0 ;;
        "version") check_install 0 && show_znetnode_version 0 ;;
        "warp") check_install 0 && warp_status 0 ;;
        "warp_status") check_install 0 && warp_status 0 ;;
        "open_ports") open_ports ;;
        "update_shell") update_shell ;;
        "help"|-h|--help) show_usage ;;
        *) show_usage
    esac
else
    show_menu
fi
