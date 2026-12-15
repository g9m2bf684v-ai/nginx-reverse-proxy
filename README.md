# Nginx Reverse Proxy Auto-Installer

Script tự động triển khai **Nginx Reverse Proxy** tích hợp cấp chứng chỉ SSL tự động qua `acme.sh` (hỗ trợ cả **Domain** lẫn **IPv4:Port**), bộ lọc User-Agent tùy chỉnh và chuyển tiếp đầy đủ địa chỉ IP thật của khách hàng về máy chủ gốc.

## Tính năng chính

- **Cài đặt 1 dòng lệnh:** Hỗ trợ truyền tham số trực tiếp qua CLI hoặc nhập tương tác an toàn qua `/dev/tty`.
- **Tự động cấp & gia hạn SSL (`acme.sh`):**
  - Tự động tách `HOST` và `PORT` từ tham số `--domain=`.
  - Hỗ trợ cấp SSL miễn phí cho **Tên miền** và **Địa chỉ IPv4** (qua Let's Encrypt `shortlived` hoặc ZeroSSL), tự động mở/đóng cổng 80 khi xác thực và thiết lập cronjob gia hạn tự động.
  - **Cơ chế Fallback thông minh:** Nếu VPS (như VPS nội địa Trung Quốc) bị nhà mạng chặn cổng 80 khiến ACME không thể xác thực, script tự động khởi tạo chứng chỉ **Self-Signed chuẩn SAN** chứa đúng địa chỉ IP để đảm bảo dịch vụ hoạt động liên tục.
- **Lọc User-Agent linh hoạt:** Hỗ trợ nhập danh sách phân tách bằng dấu phẩy `,` hoặc dấu gạch đứng `|`, tự động chuẩn hóa thành Regex cho Nginx.
- **Chuyển tiếp IP gốc (Real Client IP):** Tích hợp sẵn `X-Real-IP`, `X-Forwarded-For`, `CF-Connecting-IP`, `Host $proxy_host`, hỗ trợ SNI, WebSocket và tắt buffering.

---

## Hướng dẫn sử dụng nhanh

Các lệnh bên dưới giả định repository ở trạng thái **Public** tại `g9m2bf684v-ai/nginx-reverse-proxy`.

### 1. Cài đặt tương tác (Script tự hỏi thông số)

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nginx-reverse-proxy/main/install.sh | bash
```

### 2. Cài đặt cho Tên miền (Domain)

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nginx-reverse-proxy/main/install.sh | bash -s -- \
  --domain=sub.example.com \
  --backend=https://origin.example.com
```

### 3. Cài đặt cho IP:Port (Ví dụ VPS Trung Quốc dùng cổng tùy chỉnh)

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nginx-reverse-proxy/main/install.sh | bash -s -- \
  --domain=203.0.113.10:27979 \
  --backend=https://origin.example.com \
  --ua="Clash,Shadowrocket,Quantumult,Stash,Surge,Sing-box,Hiddify"
```

### 4. Cài đặt chế độ Full Proxy (Tắt lọc User-Agent)

```bash
curl -fsSL https://raw.githubusercontent.com/g9m2bf684v-ai/nginx-reverse-proxy/main/install.sh | bash -s -- \
  --domain=sub.example.com \
  --backend=https://origin.example.com \
  --no-ua
```

## Danh sách tham số CLI

| Tham số | Mô tả | Ví dụ |
|---|---|---|
| `--domain=` | Tên miền hoặc IP:Port lắng nghe trên Reverse Proxy (mặc định cổng 443) | `--domain=203.0.113.10:27979` |
| `--backend=` | Địa chỉ máy chủ gốc (Origin Server) cần chuyển tiếp tới | `--backend=https://panel.example.com` |
| `--ua=` | Danh sách User-Agent cho phép, phân tách bởi `,` hoặc `\|` | `--ua="Clash,Shadowrocket,Hiddify"` |
| `--no-ua` | Tắt kiểm tra User-Agent (cho phép mọi trình duyệt/ứng dụng) | `--no-ua` |
| `--self-signed` | Bỏ qua xác thực ACME, tạo ngay chứng chỉ Self-Signed chuẩn SAN | `--self-signed` |

> **Lưu ý:** Chứng chỉ Self-Signed giúp dịch vụ hoạt động ngay nhưng trình duyệt và một số ứng dụng sẽ cảnh báo chứng chỉ không hợp lệ. Hãy dùng Domain đã trỏ DNS và mở cổng 80 nếu muốn có chứng chỉ tin cậy.

## Lưu ý cấu hình trên Máy chủ gốc (Origin)

Để máy chủ đích (Nginx + Panel) ghi nhận đúng IP thật của người dùng cuối thay vì IP của máy chủ Reverse Proxy:

### 1. Trong cấu hình Nginx máy chủ gốc (thêm vào khối `http` hoặc `server`)

```nginx
set_real_ip_from <IP_MAY_CHU_REVERSE_PROXY>;
real_ip_header X-Forwarded-For;
real_ip_recursive on;
```

### 2. Trong mã nguồn Laravel / Panel (`app/Http/Middleware/TrustProxies.php`)

```php
protected $proxies = '*';
```

---

## 📁 Cấu trúc dự án

```text
.
├── install.sh   # Script cài đặt Nginx Reverse Proxy + SSL
└── README.md    # Tài liệu hướng dẫn
```

## Yêu cầu hệ thống

- Linux (Ubuntu/Debian hoặc CentOS/Rocky/AlmaLinux) với systemd.
- Quyền `root` (chạy bằng `sudo` hoặc `sudo -i`).
- Domain đã trỏ bản ghi DNS về IP VPS, hoặc IPv4 công khai của VPS.
- Cổng 80 mở để xác thực ACME (nếu muốn chứng chỉ tin cậy). Có thể dùng `--self-signed` khi VPS bị chặn cổng 80.

## Kiểm tra và quản lý sau khi cài đặt

```bash
sudo nginx -t                 # Kiểm tra cấu hình Nginx
sudo systemctl status nginx   # Xem trạng thái Nginx
sudo tail -f /var/log/nginx/error.log
```

File cấu hình Reverse Proxy được sinh tại `/etc/nginx/conf.d/youyi_proxy.conf`, chứng chỉ SSL được lưu tại `/etc/nginx/ssl/youyi_proxy/`.
