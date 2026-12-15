#!/usr/bin/env bash
# ==============================================================================
# Nginx Reverse Proxy Auto-Installer (Youyi / V2Board / Xboard)
# Hỗ trợ: Domain & IPv4:Port | acme.sh SSL (Let's Encrypt / ZeroSSL) | SAN Fallback
# ==============================================================================

set -o pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# Giá trị mặc định
RAW_DOMAIN=""
BACKEND_URL=""
RAW_UA=""
DISABLE_UA="false"
FORCE_SELFSIGNED="false"
DEFAULT_UA="Clash|Shadowrocket|Quantumult|Stash|Surge|v2ray|V2ray|Sing-box|sing-box|Hiddify|Nekobox|Nekoray|Loon|Egern|Karing|FlClash"

SSL_DIR="/etc/nginx/ssl/youyi_proxy"
NGINX_CONF="/etc/nginx/conf.d/youyi_proxy.conf"
ACME_HOME="$HOME/.acme.sh"

log_info()  { echo -e "${CYAN}[INFO]${NC} $1"; }
log_ok()    { echo -e "${GREEN}[OK]${NC} $1"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_err()   { echo -e "${RED}[ERROR]${NC} $1"; }

show_help() {
    cat <<EOF
Cách sử dụng:
  bash install.sh [TÙY CHỌN]

Tùy chọn:
  --domain=<HOST[:PORT]>     Tên miền hoặc IPv4 kèm cổng (VD: sub.example.com hoặc 1.2.3.4:27979)
  --backend=<URL>            Địa chỉ máy chủ gốc (VD: https://origin.example.com hoặc http://10.0.0.2:8080)
  --ua=<LIST>                Danh sách User-Agent cho phép, cách nhau bằng ',' hoặc '|' (nhập 'all' để tắt lọc UA)
  --no-ua                    Tắt lọc User-Agent (cho phép tất cả truy cập)
  --self-signed              Bỏ qua ACME, tạo trực tiếp chứng chỉ Self-Signed chuẩn SAN (dùng cho VPS chặn port 80)
  -h, --help                 Hiển thị hướng dẫn này
EOF
    exit 0
}

# Phân tích tham số CLI
for arg in "$@"; do
    case "$arg" in
        --domain=*)
            RAW_DOMAIN="${arg#*=}"
            ;;
        --backend=*)
            BACKEND_URL="${arg#*=}"
            ;;
        --ua=*)
            RAW_UA="${arg#*=}"
            ;;
        --no-ua)
            DISABLE_UA="true"
            ;;
        --self-signed)
            FORCE_SELFSIGNED="true"
            ;;
        -h|--help)
            show_help
            ;;
        *)
            log_warn "Tham số không nhận diện được: $arg"
            ;;
    esac
done

# Kiểm tra quyền root
if [[ "$EUID" -ne 0 ]]; then
    log_err "Vui lòng chạy script với quyền root (sudo -i hoặc sudo bash)."
    exit 1
fi

# Nhập tương tác an toàn qua /dev/tty nếu thiếu tham số (tương thích curl | bash)
if [[ -z "$RAW_DOMAIN" ]]; then
    if [[ -r /dev/tty ]]; then
        read -rp "Nhập Domain hoặc IP:Port của Reverse Proxy (VD: sub.domain.com hoặc 1.2.3.4:27979): " RAW_DOMAIN < /dev/tty
    else
        log_err "Thiếu tham số --domain= và không có terminal tương tác (/dev/tty)."
        exit 1
    fi
fi

if [[ -z "$RAW_DOMAIN" ]]; then
    log_err "Domain hoặc IP không được để trống!"
    exit 1
fi

if [[ -z "$BACKEND_URL" ]]; then
    if [[ -r /dev/tty ]]; then
        read -rp "Nhập địa chỉ Backend gốc (VD: https://panel.domain.com hoặc https://1.1.1.1:8443): " BACKEND_URL < /dev/tty
    else
        log_err "Thiếu tham số --backend= và không có terminal tương tác (/dev/tty)."
        exit 1
    fi
fi

if [[ -z "$BACKEND_URL" ]]; then
    log_err "Địa chỉ Backend gốc không được để trống!"
    exit 1
fi

# Chuẩn hóa BACKEND_URL (tự thêm https:// nếu người dùng quên nhập scheme)
if [[ ! "$BACKEND_URL" =~ ^https?:// ]]; then
    BACKEND_URL="https://${BACKEND_URL}"
fi
# Xóa dấu / thừa ở cuối URL backend
BACKEND_URL="${BACKEND_URL%/}"

# Hỏi cấu hình User-Agent nếu chưa truyền qua CLI
if [[ -z "$RAW_UA" && "$DISABLE_UA" == "false" && -r /dev/tty ]]; then
    echo -e "${YELLOW}Cấu hình lọc User-Agent (UA):${NC}"
    echo " - Nhấn Enter: Dùng danh sách App Proxy mặc định"
    echo " - Nhập 'all': Tắt lọc UA (Full Proxy)"
    echo " - Hoặc nhập danh sách UA cách nhau bằng dấu phẩy (,) hoặc gạch đứng (|)"
    read -rp "Nhập User-Agent [Mặc định]: " RAW_UA < /dev/tty
fi

# Chuẩn hóa chuỗi User-Agent
FINAL_UA_REGEX=""
if [[ "$DISABLE_UA" == "true" || "${RAW_UA,,}" == "all" || "${RAW_UA,,}" == "none" ]]; then
    DISABLE_UA="true"
elif [[ -z "$RAW_UA" ]]; then
    FINAL_UA_REGEX="$DEFAULT_UA"
else
    # Thay dấu phẩy thành |, xóa khoảng trắng thừa và dấu | dư ở đầu/cuối
    CLEAN_UA=$(echo "$RAW_UA" | sed -E 's/[[:space:]]*,[[:space:]]*/|/g; s/[[:space:]]*\|[[:space:]]*/|/g; s/^\|+//; s/\|+$//')
    FINAL_UA_REGEX="$CLEAN_UA"
fi

# Tách HOST và PORT từ RAW_DOMAIN (loại bỏ http:// hoặc https:// nếu có)
CLEAN_TARGET=$(echo "$RAW_DOMAIN" | sed -E 's#^https?://##; s#/.*$##')
if [[ "$CLEAN_TARGET" == *:* ]]; then
    HOST="${CLEAN_TARGET%%:*}"
    PORT="${CLEAN_TARGET##*:}"
else
    HOST="$CLEAN_TARGET"
    PORT="443"
fi

# Kiểm tra PORT hợp lệ
if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 )); then
    log_err "Cổng (Port) không hợp lệ: $PORT"
    exit 1
fi

# Nhận diện HOST là IPv4 hay Domain
IS_IP="false"
if [[ "$HOST" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    IS_IP="true"
    log_info "Phát hiện mục tiêu là Địa chỉ IPv4: ${HOST} | Cổng SSL: ${PORT}"
else
    log_info "Phát hiện mục tiêu là Tên miền (Domain): ${HOST} | Cổng SSL: ${PORT}"
fi

# Cài đặt các gói phụ thuộc
install_dependencies() {
    log_info "Đang cài đặt Nginx, OpenSSL, Socat, Curl và Cron..."
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y >/dev/null 2>&1
        apt-get install -y nginx openssl curl socat cron lsof >/dev/null 2>&1
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y nginx openssl curl socat cronie lsof >/dev/null 2>&1
    elif command -v yum >/dev/null 2>&1; then
        yum install -y nginx openssl curl socat cronie lsof >/dev/null 2>&1
    else
        log_err "Không hỗ trợ trình quản lý gói trên hệ điều hành này."
        exit 1
    fi
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl enable cron >/dev/null 2>&1 || systemctl enable crond >/dev/null 2>&1 || true
    systemctl start cron >/dev/null 2>&1 || systemctl start crond >/dev/null 2>&1 || true
}

# Mở cổng tường lửa tạm thời hoặc cố định nếu có UFW / Firewalld
configure_firewall() {
    local target_port="$1"
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
        ufw allow "${target_port}/tcp" >/dev/null 2>&1 || true
    elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld; then
        firewall-cmd --permanent --add-port="${target_port}/tcp" >/dev/null 2>&1 || true
        firewall-cmd --reload >/dev/null 2>&1 || true
    fi
}

# Tạo chứng chỉ Self-Signed chuẩn SAN (Subject Alternative Name)
generate_self_signed_cert() {
    log_warn "Đang khởi tạo chứng chỉ SSL Self-Signed chuẩn SAN cho ${HOST}..."
    mkdir -p "$SSL_DIR"

    local san_ext=""
    if [[ "$IS_IP" == "true" ]]; then
        san_ext="subjectAltName = IP:${HOST}"
    else
        san_ext="subjectAltName = DNS:${HOST}"
    fi

    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
        -keyout "${SSL_DIR}/privkey.pem" \
        -out "${SSL_DIR}/fullchain.pem" \
        -subj "/CN=${HOST}" \
        -addext "${san_ext}" >/dev/null 2>&1

    if [[ ! -f "${SSL_DIR}/fullchain.pem" || ! -f "${SSL_DIR}/privkey.pem" ]]; then
        log_err "Không thể tạo chứng chỉ Self-Signed bằng OpenSSL!"
        exit 1
    fi
    log_ok "Đã tạo thành công chứng chỉ Self-Signed (hạn 10 năm) tại ${SSL_DIR}"
}

# Cài đặt acme.sh và xin chứng chỉ SSL
issue_ssl_certificate() {
    mkdir -p "$SSL_DIR"

    if [[ "$FORCE_SELFSIGNED" == "true" ]]; then
        generate_self_signed_cert
        return 0
    fi

    if [[ ! -f "${ACME_HOME}/acme.sh" ]]; then
        log_info "Đang cài đặt acme.sh..."
        curl -fsSL https://get.acme.sh | sh -s email="admin@${HOST//./-}.local" >/dev/null 2>&1
    fi

    if [[ ! -f "${ACME_HOME}/acme.sh" ]]; then
        log_warn "Cài đặt acme.sh thất bại. Chuyển sang chế độ tạo chứng chỉ Self-Signed..."
        generate_self_signed_cert
        return 0
    fi

    # Kiểm tra trạng thái cổng 80 trước khi chạy standalone HTTP-01
    local port80_was_free="true"
    local nginx_was_active="false"
    if systemctl is-active --quiet nginx; then
        nginx_was_active="true"
    fi

    if lsof -i :80 -sTCP:LISTEN >/dev/null 2>&1 || ss -tlnp 2>/dev/null | grep -q ':80 '; then
        port80_was_free="false"
        if [[ "$nginx_was_active" == "true" ]]; then
            log_info "Tạm dừng Nginx để giải phóng cổng 80 phục vụ xác thực ACME..."
            systemctl stop nginx
        fi
    else
        configure_firewall 80
    fi

    local issue_success="false"

    if [[ "$IS_IP" == "true" ]]; then
        log_info "Đang xin chứng chỉ SSL cho IP ${HOST} qua Let's Encrypt (profile shortlived)..."
        "${ACME_HOME}/acme.sh" --issue \
            --standalone \
            --server letsencrypt \
            --certificate-profile shortlived \
            -d "$HOST" \
            --keylength ec-256 \
            --force >/dev/null 2>&1

        if [[ $? -eq 0 ]]; then
            issue_success="true"
        else
            log_warn "Let's Encrypt không cấp được cho IP ${HOST}, thử chuyển sang ZeroSSL..."
            "${ACME_HOME}/acme.sh" --issue \
                --standalone \
                --server zerossl \
                -d "$HOST" \
                --keylength ec-256 \
                --force >/dev/null 2>&1
            if [[ $? -eq 0 ]]; then
                issue_success="true"
            fi
        fi
    else
        log_info "Đang xin chứng chỉ SSL cho Domain ${HOST} qua Let's Encrypt..."
        "${ACME_HOME}/acme.sh" --issue \
            --standalone \
            --server letsencrypt \
            -d "$HOST" \
            --keylength ec-256 \
            --force >/dev/null 2>&1

        if [[ $? -eq 0 ]]; then
            issue_success="true"
        else
            log_warn "Let's Encrypt thất bại, thử chuyển sang ZeroSSL cho Domain ${HOST}..."
            "${ACME_HOME}/acme.sh" --issue \
                --standalone \
                --server zerossl \
                -d "$HOST" \
                --keylength ec-256 \
                --force >/dev/null 2>&1
            if [[ $? -eq 0 ]]; then
                issue_success="true"
            fi
        fi
    fi

    if [[ "$issue_success" == "true" ]]; then
        "${ACME_HOME}/acme.sh" --install-cert -d "$HOST" --ecc \
            --key-file       "${SSL_DIR}/privkey.pem" \
            --fullchain-file "${SSL_DIR}/fullchain.pem" \
            --reloadcmd      "systemctl reload nginx" >/dev/null 2>&1

        # Kích hoạt tự động nâng cấp acme.sh và cronjob gia hạn
        "${ACME_HOME}/acme.sh" --upgrade --auto-upgrade >/dev/null 2>&1 || true
        log_ok "Đã cấp và cài đặt chứng chỉ SSL hợp lệ thành công cho ${HOST}!"
    else
        log_warn "Xác thực ACME cổng 80 không thành công (có thể do VPS tại Trung Quốc bị nhà mạng chặn cổng 80 hoặc chưa trỏ DNS)."
        log_warn "Tự động kích hoạt cơ chế Fallback: Tạo chứng chỉ Self-Signed chuẩn SAN để không gián đoạn dịch vụ..."
        generate_self_signed_cert
    fi

    # Đóng lại cổng 80 trên UFW nếu trước đó cổng 80 trống và không dùng làm cổng chính
    if [[ "$port80_was_free" == "true" && "$PORT" != "80" ]]; then
        if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
            ufw delete allow 80/tcp >/dev/null 2>&1 || true
        fi
    fi
}

# Ghi file cấu hình Nginx Reverse Proxy
write_nginx_config() {
    log_info "Đang xuất cấu hình Nginx tại ${NGINX_CONF}..."
    rm -f /etc/nginx/sites-enabled/default

    local ua_block=""
    if [[ "$DISABLE_UA" == "false" && -n "$FINAL_UA_REGEX" ]]; then
        ua_block="
    # Bộ lọc User-Agent chỉ cho phép ứng dụng Proxy hợp lệ
    if (\$http_user_agent !~* \"(${FINAL_UA_REGEX})\") {
        return 403;
    }"
    fi

    local http_redirect_block=""
    if [[ "$IS_IP" == "false" && "$PORT" == "443" ]]; then
        http_redirect_block="
server {
    listen 80;
    listen [::]:80;
    server_name ${HOST};
    return 301 https://\$host\$request_uri;
}
"
    fi

    cat > "$NGINX_CONF" <<EOF
${http_redirect_block}
server {
    listen ${PORT} ssl http2;
    listen [::]:${PORT} ssl http2;
    server_name ${HOST};

    ssl_certificate     ${SSL_DIR}/fullchain.pem;
    ssl_certificate_key ${SSL_DIR}/privkey.pem;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305;
    ssl_prefer_server_ciphers off;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 1d;

    client_max_body_size 50m;

    location / {${ua_block}
        proxy_pass ${BACKEND_URL};

        # Chuyển tiếp IP thật của khách hàng về máy chủ gốc
        proxy_set_header Host \$proxy_host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header CF-Connecting-IP \$remote_addr;

        # Tối ưu hóa SNI, HTTP/1.1, WebSocket và tắt Buffering
        proxy_ssl_server_name on;
        proxy_ssl_verify off;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_buffering off;
        proxy_request_buffering off;

        proxy_connect_timeout 30s;
        proxy_read_timeout 86400s;
        proxy_send_timeout 86400s;
    }
}
EOF
}

# Thực thi quy trình cài đặt
install_dependencies
configure_firewall "$PORT"
issue_ssl_certificate
write_nginx_config

log_info "Đang kiểm tra cú pháp Nginx và khởi động dịch vụ..."
if nginx -t; then
    systemctl restart nginx
    echo ""
    echo -e "${GREEN}================================================================${NC}"
    echo -e "${GREEN} CÀI ĐẶT NGINX REVERSE PROXY THÀNH CÔNG!${NC}"
    echo -e "${GREEN}================================================================${NC}"
    echo -e " • Địa chỉ truy cập : ${CYAN}https://${HOST}:${PORT}${NC}"
    echo -e " • Máy chủ Backend  : ${CYAN}${BACKEND_URL}${NC}"
    if [[ "$DISABLE_UA" == "true" ]]; then
        echo -e " • Lọc User-Agent   : ${YELLOW}Đã tắt (Full Proxy)${NC}"
    else
        echo -e " • Lọc User-Agent   : ${GREEN}Đang bật${NC}"
    fi
    echo -e " • Chuyển tiếp IP   : ${GREEN}X-Real-IP / X-Forwarded-For / CF-Connecting-IP${NC}"
    echo -e " • File cấu hình    : ${CYAN}${NGINX_CONF}${NC}"
    echo -e "${GREEN}================================================================${NC}"
else
    log_err "Cấu hình Nginx phát sinh lỗi! Vui lòng chạy 'nginx -t' để kiểm tra chi tiết."
    exit 1
fi
