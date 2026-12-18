# ZNetNode

Backend node cho panel **ZicBoard V3**, dựa trên xray-core đã chỉnh sửa. Đây là bản riêng của
`trantuan668`, phát triển từ dự án upstream [ZicNode](https://github.com/kutycma/zicnode)
(MPL-2.0) — xem `NOTICE` và `LICENSE`.

- Hướng dẫn cài đặt & vận hành chi tiết: [`znetnode_setup_guide.md`](znetnode_setup_guide.md)
- Hỗ trợ giao thức: `shadowsocks`, `vmess`, `vless`, `trojan`, `tuic`, `hysteria2`, `anytls`
- Yêu cầu: Linux 64-bit (x86_64/arm64), root, systemd/OpenRC, không chạy trong Docker theo script quản trị.

## Tương thích panel

ZNetNode giữ nguyên hợp đồng API với ZicBoard (đã kiểm chứng với ZicBoard 3.3.0):

- `node_type=zicnode` (giữ nguyên tên loại node phía panel)
- `GET  /api/v3/server/config`
- `GET  /api/v3/server/UniProxy/user` (msgpack + ETag)
- `POST /api/v3/server/UniProxy/push`
- `POST /api/v3/server/UniProxy/alive`
- `POST /api/v3/server/UniProxy/cert/report`

Trong Admin ZicBoard luôn chọn **loại node `zicnode`** khi tạo node cho ZNetNode.

## Cài đặt nhanh (Linux VPS, root)

Khuyến nghị dùng kho phát hành riêng (xem [`docs/RELEASE.md`](docs/RELEASE.md)),
hoặc dùng GitHub Releases làm kênh dự phòng.

```bash
# Từ kho phát hành riêng (có kiểm tra SHA256)
curl -fsSL https://releases.example.com/znetnode/scripts/install.sh | \
  bash -s -- --release-base-url https://releases.example.com/znetnode \
  --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>

# Hoặc từ GitHub Releases (asset cần có .sha256)
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh && \
bash install.sh --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>
```

Cài tương tác:

```bash
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh && bash install.sh
```

Kho phát hành riêng được lưu vào `/etc/znetnode/release.conf` (quyền `600`) và
được dùng lại cho `znetnode update` / `znetnode update_shell`. Installer luôn
xác minh SHA256 trước khi thay binary, giữ nguyên cấu hình và tự phục hồi bản cũ
nếu bản mới không khởi động được.

Quản trị sau khi cài:

```bash
znetnode              # menu tương tác (0-16)
znetnode status | start | stop | restart | log | update
znetnode add-node     # thêm node thứ 2 vào cùng VPS
znetnode nodes        # liệt kê node (ApiKey được che)
znetnode open_ports   # mở toàn bộ cổng (tắt firewall) — chỉ dùng khi cần
znetnode help
```

Cấu hình mặc định: `/etc/znetnode/config.json` (quyền `600`).

```json
{
  "Log": { "Level": "error", "Output": "", "Access": "" },
  "Nodes": [
    { "ApiHost": "https://panel.example.com/", "NodeID": 1, "ApiKey": "SERVER_TOKEN", "Timeout": 15 }
  ]
}
```

Service: `znetnode.service` — binary `/usr/local/znetnode/znetnode`, CLI `/usr/bin/znetnode`.

## Build từ source & phát hành

Yêu cầu Go 1.26.x (`go.mod` khai báo `go 1.26.1`) và `GOEXPERIMENT=jsonv2`.
Dependency Go đã được vendor trong `vendor/`; geo data được pin trong
`assets/geo/`, nên có thể build offline:

```bash
GOPROXY=off GOEXPERIMENT=jsonv2 go build -mod=vendor -trimpath \
  -ldflags "-X 'github.com/trantuan668/znetnode/cmd.version=v0.1.7' -s -w -buildid=" \
  -o build/znetnode .
```

Hoặc `make build` / `make build-all` / `make test` (xem `Makefile`).

Tạo bộ phát hành riêng (zip + SHA256 + manifest + script) bằng công cụ Go:

```bash
go run -mod=vendor ./tools/releaser -version v0.1.8-own1 -out dist \
  -default-base-url https://releases.example.com/znetnode
```

Xem hướng dẫn đầy đủ tại [`docs/RELEASE.md`](docs/RELEASE.md). CI phát hành
(GitHub Releases dự phòng) nằm ở `.github/workflows/release.yml` (asset
`znetnode-<os>-<arch>.zip` + `.zip.sha256` + `.dgst`).

Windows (PowerShell):

```powershell
$env:GOEXPERIMENT='jsonv2'
D:\web\tools\go\bin\go.exe build -mod=vendor -trimpath -ldflags "-s -w" -o build\znetnode.exe .
```

## Cấu trúc mã nguồn

| Thư mục | Vai trò |
|---|---|
| `main.go`, `cmd/` | CLI (`server`, `version`), vòng đời tiến trình, reload |
| `api/zicboard/` | Client gọi panel ZicBoard: config, user, push, alive, cert report |
| `node/` | Controller node, quản lý inbound, chứng chỉ ACME, task định kỳ |
| `core/` | Bọc xray-core: dựng inbound/outbound, WARP, dispatcher, certificate |
| `conf/` | Nạp cấu hình (viper), cấu trúc `Nodes[]`, hot-reload file |
| `common/` | Tiện ích: counter traffic, crypt, ratelimit, task, systime |
| `limiter/` | Giới hạn kết nối/tốc độ |
| `script/` | `install.sh`, `znetnode.sh` (menu quản trị), `test_multi_node.sh` |
| `assets/geo/` | Geo data pin sẵn (`geoip.dat`, `geosite.dat`, `SHA256SUMS`) |
| `tools/releaser/` | Công cụ build/đóng gói kho phát hành riêng |
| `vendor/` | Dependency Go đã vendor (build offline) |
| `docs/RELEASE.md` | Quy trình phát hành, kho riêng, checksum & rollback |

## Tính năng cần core đóng của panel

Cấu hình `Reality (tls=2)`, `xhttp`, `encryption`, `ECH`, `anytls` do panel xử lý qua binary
`zicboard-core` (RPC nội bộ). ZNetNode chỉ tiêu thụ cấu hình panel gửi về; các cấu hình
`vless/vmess/trojan/shadowsocks` + TLS thường hoạt động hoàn toàn bằng mã nguồn mở.

## Ghi chú sở hữu & phát triển

- **License:** MPL-2.0 (kế thừa từ upstream). Được sửa và dùng thương mại; khi phân phối
  bản đã sửa phải công bố mã nguồn các file đã sửa. Xem `LICENSE` và `NOTICE`.
- **Quy ước khi sửa:** không đổi `node_type=zicnode` và các đường dẫn `/api/v3/server/*`
  nếu muốn giữ tương thích panel hiện tại.
- **Upstream:** `git remote -v` — `origin` là repo này, `upstream` trỏ về `kutycma/zicnode`
  để tham chiếu/merge bản vá gốc.
- **Nhánh:** `main` — commit rebrand tách khỏi lịch sử upstream để dễ theo dõi thay đổi.
- **Phát hành riêng:** xem [`docs/RELEASE.md`](docs/RELEASE.md) — build offline bằng
  `vendor/`, geo pin trong `assets/geo/`, installer kiểm tra SHA256 + rollback.
