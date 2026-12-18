# HƯỚNG DẪN CÀI ĐẶT & VẬN HÀNH ZNETNODE VỚI ZICBOARD V3

Tài liệu này hướng dẫn từng bước cài đặt **ZNetNode** (backend node chạy trên VPS Linux) và kết nối với panel **ZicBoard V3**.

- Mã nguồn: <https://github.com/trantuan668/znetnode>
- Giấy phép: MPL-2.0 (xem `LICENSE`, `NOTICE`) — phát triển từ dự án upstream [ZicNode](https://github.com/kutycma/zicnode)

---

## 1. YÊU CẦU HỆ THỐNG

- VPS Linux **64-bit** (x86_64 hoặc arm64), quyền `root`.
- Hệ điều hành được script hỗ trợ: Ubuntu ≥ 16, Debian ≥ 8, CentOS/Rocky/Alma/Oracle ≥ 7, Arch Linux, Alpine.
- `systemd` (hoặc OpenRC với Alpine) — script quản trị không áp dụng cho Docker.
- Mở cổng inbound của node trên firewall (cổng khai báo trong bản ghi node trên panel).
- Panel ZicBoard V3 truy cập được qua HTTPS.

---

## 2. LẤY THÔNG TIN TỪ PANEL ZICBOARD

Đăng nhập trang quản trị ZicBoard và chuẩn bị 3 thông số:

### 2.1. Địa chỉ API Host
URL truy cập panel, **có dấu `/` ở cuối**, ví dụ: `https://panel.example.com/`.
Script sẽ tự thêm `/` nếu thiếu khi dùng `znetnode add-node`.

### 2.2. Server Token (ApiKey)
Khóa bí mật dùng chung để xác thực node với panel.

- Lấy tại: **Admin → Cài đặt hệ thống → Cài đặt Node** (trường `server_token`).
- Trên server panel, giá trị được lưu trong `config/zicboard.php` dưới khóa `'server_token'`.
- Nếu chưa có, tạo chuỗi ngẫu nhiên dài (ví dụ 48 ký tự hex) rồi lưu cài đặt.

### 2.3. Node ID và bản ghi Node
1. Vào **Admin → Quản lý máy chủ → Thêm Node**.
2. **Loại Node:** chọn **`zicnode`** (bắt buộc — đây là loại node của ZNetNode).
   Không chọn `VMess`/`VLess`/`Trojan`/`Shadowsocks` legacy (các loại đó dùng cho backend UniProxy/V2bZ).
3. Giao thức hỗ trợ: `shadowsocks`, `vmess`, `vless`, `trojan`, `tuic`, `hysteria2`, `anytls`.
4. Nhập `host` (IP/domain khách kết nối), `server_port` (cổng lắng nghe), giao thức, TLS/network nếu cần, rồi lưu.
5. Hệ thống cấp **Node ID** (số nguyên: `1`, `2`, `3`…).

> **Lưu ý về core đóng của panel:** cấu hình không dùng tính năng được bảo vệ
> (ví dụ `vless/vmess/trojan/shadowsocks` + TLS thường, `network` `tcp/ws/grpc`) sẽ chạy hoàn toàn bằng mã nguồn mở.
> Các cấu hình `Reality (tls=2)`, `xhttp`, `encryption`, `ECH`, `anytls` cần binary `zicboard-core` cài trên panel.

---

## 3. CÀI ĐẶT TRÊN VPS

SSH vào VPS bằng `root` và chọn một trong các cách sau.

### Cách A — Cài nhanh không tương tác (khuyên dùng)

Từ kho phát hành riêng (khuyến nghị, có xác minh SHA256):

```bash
curl -fsSL https://releases.example.com/znetnode/scripts/install.sh | \
  bash -s -- --release-base-url https://releases.example.com/znetnode \
  --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>
```

Nếu script trên kho đã được bake sẵn URL (tạo bằng `-default-base-url`), có thể
bỏ `--release-base-url`. Xem quy trình tạo kho riêng tại `docs/RELEASE.md`.

Hoặc dùng GitHub Releases làm kênh dự phòng (asset cần có `.zip.sha256`):

```bash
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh && \
bash install.sh --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>
```

Ví dụ:
```bash
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh && \
bash install.sh --api-host https://panel.example.com/ --node-id 1 --api-key mysecrettoken123
```

### Cách B — Cài tương tác

```bash
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh && bash install.sh
```

Script hỏi lần lượt:

1. *Phát hiện đây là lần đầu tiên bạn cài đặt znetnode, bạn có muốn tự động tạo tệp cấu hình `/etc/znetnode/config.json` không? (y/n):* → gõ `y`
2. *Địa chỉ API của Panel [Định dạng: https://example.com/]:* → nhập `https://panel.example.com/`
3. *ID của Node:* → nhập Node ID (ví dụ `1`)
4. *Mã bảo mật kết nối Node (Server Token):* → dán Server Token

### Cách C — Chỉ định phiên bản cụ thể

Tham số vị trí đầu tiên là tag phiên bản (ví dụ `v0.1.7`):

```bash
bash install.sh v0.1.7 --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>
```

Xem trợ giúp: `bash install.sh --help`

### Vị trí sau khi cài đặt

| Thành phần | Đường dẫn |
|---|---|
| Binary | `/usr/local/znetnode/znetnode` |
| Cấu hình | `/etc/znetnode/config.json` (quyền `600`) |
| Geo data | `/etc/znetnode/geoip.dat`, `/etc/znetnode/geosite.dat` (và `/usr/local/znetnode/`) |
| Cấu hình kho phát hành (nếu dùng mirror) | `/etc/znetnode/release.conf` (quyền `600`) |
| Service | `/etc/systemd/system/znetnode.service` (Alpine: `/etc/init.d/znetnode`) |
| Script quản trị | `/usr/bin/znetnode` |
| Log | `journalctl -u znetnode.service` |

---

## 4. KIỂM TRA SAU CÀI ĐẶT

```bash
znetnode status        # trạng thái service
znetnode version       # phiên bản đang chạy
znetnode log           # xem log thực tế (Ctrl+C để thoát)
znetnode nodes         # liệt kê node đã cấu hình (ApiKey được che)
```

Log khởi động thành công có dạng:

```text
ZNetNode v0.1.7 (A ZicBoard backend based on modified xray-core)
level=info msg=Got nodes info from server
level=info msg=Added 1 new users tag=[https://panel.example.com/]-vless:1
level=info msg=Nodes started
```

Trên panel: bản ghi node phải hiển thị hoạt động; tạo gói + user + subscription rồi lấy link đăng ký ở trang người dùng để test kết nối.

### Cấu hình mẫu `/etc/znetnode/config.json`

```json
{
  "Log": { "Level": "error", "Output": "", "Access": "" },
  "Nodes": [
    {
      "ApiHost": "https://panel.example.com/",
      "NodeID": 1,
      "ApiKey": "SERVER_TOKEN",
      "Timeout": 15
    }
  ]
}
```

- `Log.Level`: `error` (mặc định), `info`, `debug`.
- `Log.Output` / `Log.Access`: đường dẫn file log nếu muốn ghi ra file.
- `Timeout`: giây (mặc định 15). `RetryCount`: số lần thử lại (mặc định 1).

---

## 5. LỆNH QUẢN TRỊ

Gõ `znetnode` (không tham số) để mở menu tương tác:

| Mục | Chức năng |
|---|---|
| 0 | Sửa cấu hình `config.json` |
| 1 / 2 / 3 | Cài đặt / Cập nhật / Gỡ cài đặt |
| 4 / 5 / 6 | Khởi động / Dừng / Khởi động lại |
| 7 / 8 | Xem trạng thái / Xem log |
| 9 / 10 | Bật / Tắt tự khởi động cùng hệ thống |
| 11 | Xem phiên bản |
| 12 | Cập nhật script quản trị |
| 13 | Tạo tệp cấu hình (hỏi ApiHost, NodeID, Server Token) |
| 14 | Mở toàn bộ cổng mạng của VPS (tắt firewall — chỉ dùng khi cần) |
| 15 | Kiểm tra trạng thái WARP |
| 16 | Thoát |

Dùng trực tiếp bằng tham số:

```text
znetnode start | stop | restart | status | enable | disable | log
znetnode generate      - Tạo tệp cấu hình
znetnode add-node      - Thêm node vào VPS hiện tại
znetnode nodes         - Liệt kê node
znetnode update        - Cập nhật bản mới nhất
znetnode update v0.1.7 - Cài phiên bản chỉ định
znetnode install | uninstall
znetnode version
znetnode warp | warp_status   - Kiểm tra WARP
znetnode open_ports    - Mở toàn bộ cổng tường lửa (như mục 14)
znetnode help          - Hiển thị trợ giúp
```

---

## 6. CHẠY NHIỀU NODE TRÊN CÙNG MỘT VPS

ZNetNode hỗ trợ nhiều node trong cùng một tiến trình và cùng một service. Với mỗi node bổ sung:

1. Tạo bản ghi node mới trên ZicBoard (loại `zicnode`, `NodeID` khác, cổng lắng nghe khác).
2. Trên VPS chạy:

```bash
znetnode add-node
znetnode nodes
```

`add-node` sẽ:
- Kiểm tra node trùng (`ApiHost` + `NodeID`) trước khi thêm.
- Gọi thử `GET {ApiHost}/api/v3/server/config?node_type=zicnode&node_id=...` để xác thực token với panel.
- Sao lưu `/etc/znetnode/config.json` thành `.bak`, thêm phần tử vào `Nodes[]`, khởi động lại dịch vụ.
- Tự phục hồi cấu hình cũ (và báo lỗi) nếu khởi động lại thất bại.
- `znetnode nodes` luôn che `ApiKey` (chỉ hiện 4 ký tự đầu/cuối).

Ví dụ sau khi thêm node thứ hai:

```json
{
  "Log": { "Level": "error", "Output": "", "Access": "" },
  "Nodes": [
    { "ApiHost": "https://panel.example.com/", "NodeID": 1, "ApiKey": "SERVER_TOKEN", "Timeout": 15 },
    { "ApiHost": "https://panel.example.com/", "NodeID": 2, "ApiKey": "SERVER_TOKEN", "Timeout": 15 }
  ]
}
```

Lưu ý:
- Hai node không được dùng cùng cổng trên cùng địa chỉ IP.
- Nếu hai node thuộc hai panel khác nhau nhưng trùng `NodeID`, cấu hình đường dẫn chứng chỉ riêng để tránh ghi đè `node-<id>.cer` / `node-<id>.key`.

---

## 7. QUY TRÌNH KẾT NỐI & XỬ LÝ SỰ CỐ

### 7.1. Quy trình kết nối

1. **Lấy cấu hình:** `GET /api/v3/server/config?node_type=zicnode&node_id=<id>&token=<token>`
2. **Lấy danh sách user:** `GET /api/v3/server/UniProxy/user` (hỗ trợ msgpack + ETag — không tải lại khi không đổi).
3. **Báo traffic:** `POST /api/v3/server/UniProxy/push` — dữ liệu dạng `{ "<subscription_id>": [upload, download] }`.
4. **Báo IP online:** `POST /api/v3/server/UniProxy/alive`.
5. **Báo trạng thái chứng chỉ ACME (nếu bật auto TLS):** `POST /api/v3/server/UniProxy/cert/report`.

### 7.2. Lỗi thường gặp

| Lỗi trong log | Nguyên nhân | Cách sửa |
|---|---|---|
| `missing base_config from ZicBoard` | Panel trả về dữ liệu không đúng định dạng ZicBoard (sai URL, sai panel, hoặc chưa cấu hình `server_token`). | Kiểm tra `ApiHost` đúng panel ZicBoard, có `/` cuối. |
| `token is error` / `token is null` (panel trả) | `ApiKey` không khớp `server_token` của panel. | Chạy `znetnode` → mục `0` sửa `config.json`, hoặc sửa trực tiếp `ApiKey`; khởi động lại. |
| `server is not exist` / `Máy chủ không tồn tại` | `NodeID` chưa tồn tại trên panel. | Tạo node trên panel hoặc sửa lại `NodeID`. |
| `unsupported node type "x": expected zicnode` | Bản ghi node chọn sai loại (ví dụ chọn VMess/VLess legacy). | Sửa/xoá và tạo node loại `zicnode`. |
| `unsupported panel "x": ZNetNode only connects to ZicBoard` | Panel không phải ZicBoard. | Dùng đúng panel ZicBoard V3. |
| `unsupport protocol: hysteria` | Node dùng giao thức cũ `hysteria` (v1). | Đổi sang `hysteria2` (hoặc `vless`/`vmess`/`trojan`/`shadowsocks`/`tuic`/`anytls`). |
| `start runtime failed ... bind: address already in use` | Cổng inbound bị tiến trình khác chiếm (hoặc 2 node trùng cổng). | Đổi cổng hoặc dừng tiến trình đang giữ cổng. |
| `Load config file failed` | `config.json` sai cú pháp JSON hoặc sai đường dẫn. | Kiểm tra bằng `jq . /etc/znetnode/config.json`. |
| Không kết nối được, log Timeout | Firewall VPS chặn cổng hoặc panel không truy cập được. | Mở đúng cổng inbound; chỉ dùng `znetnode open_ports` khi thật cần vì lệnh này tắt toàn bộ firewall (ufw/firewalld/iptables). |
| `znetnode log` không có gì | Service chưa chạy hoặc chưa cài. | `znetnode status`, `znetnode install`. |

---

## 8. BẢO MẬT & VẬN HÀNH

- Bảo vệ `Server Token` như mật khẩu root; không đưa lên git/chat/log công khai.
- File cấu hình được tạo với quyền `600` (chỉ root đọc). Nếu tự tạo thủ công: `chmod 600 /etc/znetnode/config.json`.
- Luôn dùng HTTPS cho `ApiHost`.
- Hạn chế dùng `znetnode open_ports` / mục 14: lệnh này **tắt toàn bộ firewall** (firewalld, ufw, iptables). Trên production chỉ mở cổng inbound cần thiết.
- Nên đổi `server_token` định kỳ và xoay lại token nếu nghi lộ.
- Theo dõi log bằng `journalctl -u znetnode.service` hoặc cấu hình `Log.Output`.

---

## 9. CẬP NHẬT, GỠ CÀI ĐẶT

```bash
znetnode update          # cập nhật bản mới nhất từ kho đã cấu hình (mirror hoặc GitHub)
znetnode update v0.1.7   # cài đúng phiên bản
znetnode uninstall       # gỡ service, binary, cấu hình (/etc/znetnode)
```

Ghi chú:

- `install.sh` và `znetnode update` tự xác minh SHA256 trước khi thay binary; nếu
  tải/xác minh/giải nén lỗi thì bản đang chạy không bị ảnh hưởng.
- Khi cập nhật, `/etc/znetnode/config.json` được giữ nguyên. Nếu bản mới không
  khởi động được, script tự phục hồi binary + geo cũ và restart lại bản cũ.
- Kho phát hành riêng được lưu trong `/etc/znetnode/release.conf` (hoặc biến môi
  trường `ZNETNODE_RELEASE_BASE_URL`). Nếu chưa cấu hình, script dùng GitHub
  Releases dự phòng.

---

## 10. PHÁT TRIỂN & GIẤY PHÉP

- Yêu cầu build: Go 1.26.x (`go.mod` khai báo `go 1.26.1`) và `GOEXPERIMENT=jsonv2`.
  Dependency Go đã vendor trong `vendor/`, geo data pin trong `assets/geo/`.

```bash
GOPROXY=off GOEXPERIMENT=jsonv2 go build -mod=vendor -trimpath \
  -ldflags "-X 'github.com/trantuan668/znetnode/cmd.version=v0.1.7' -s -w -buildid=" \
  -o build/znetnode .
```

Hoặc `make build`, `make test`. Tạo bộ phát hành riêng (zip + SHA256 + manifest
+ script) bằng `go run -mod=vendor ./tools/releaser -version <tag> -out dist
-default-base-url https://releases.example.com/znetnode`; chi tiết xem
`docs/RELEASE.md`. CI phát hành dự phòng nằm ở `.github/workflows/release.yml`
(asset `znetnode-<os>-<arch>.zip` + `.zip.sha256` + `.dgst`).

- Giấy phép **MPL-2.0**: được sửa và dùng thương mại; khi phân phối bản đã sửa phải công bố mã nguồn các file đã sửa.
- Khi nâng cấp, **không đổi** các chuỗi giao thức với panel: `node_type=zicnode` và các đường dẫn `/api/v3/server/*`, `/api/v3/server/UniProxy/*`.
- Upstream tham chiếu: <https://github.com/kutycma/zicnode> (`git fetch upstream` để lấy bản vá gốc).
