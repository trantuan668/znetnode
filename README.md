# ZNetNode

Backend node cho panel **ZicBoard**, dựa trên xray-core đã chỉnh sửa. Đây là bản riêng
của `trantuan668`, phát triển từ dự án upstream [ZicNode](https://github.com/kutycma/zicnode)
(MPL-2.0) — xem `NOTICE` và `LICENSE`.

## Tương thích panel

ZNetNode giữ nguyên hợp đồng API với ZicBoard (đã kiểm chứng với ZicBoard 3.3.0):

- `node_type=zicnode` (giữ nguyên tên loại node phía panel)
- `GET  /api/v3/server/config`
- `GET  /api/v3/server/UniProxy/user`
- `POST /api/v3/server/UniProxy/push`
- `POST /api/v3/server/UniProxy/alive`
- `POST /api/v3/server/UniProxy/cert/report`

## Cài đặt (Linux VPS)

```bash
wget -N https://raw.githubusercontent.com/trantuan668/znetnode/main/script/install.sh
bash install.sh --api-host https://panel.example.com/ --node-id 1 --api-key <server_token>
znetnode status
znetnode log
```

Cấu hình mặc định: `/etc/znetnode/config.json`

```json
{
  "Log": { "Level": "info", "Output": "", "Access": "" },
  "Nodes": [
    { "ApiHost": "https://panel.example.com/", "NodeID": 1, "ApiKey": "SERVER_TOKEN", "Timeout": 15 }
  ]
}
```

Service: `znetnode.service` — binary `/usr/local/znetnode/znetnode`, CLI `/usr/bin/znetnode`.

## Build từ source

Yêu cầu Go 1.26.x (`go.mod` khai báo `go 1.26.1`) và `GOEXPERIMENT=jsonv2`.

```bash
GOEXPERIMENT=jsonv2 go build -trimpath \
  -ldflags "-X 'github.com/trantuan668/znetnode/cmd.version=v0.1.7' -s -w -buildid=" \
  -o build/znetnode .
```

Hoặc dùng `make build` / `make build-all` (xem `Makefile`). CI release nằm ở
`.github/workflows/release.yml` (asset `znetnode-<os>-<arch>.zip` + `.dgst`).

Windows (PowerShell):

```powershell
$env:GOEXPERIMENT='jsonv2'
D:\web\tools\go\bin\go.exe build -trimpath -ldflags "-s -w" -o build\znetnode.exe .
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

## Ghi chú sở hữu & phát triển

- **License:** MPL-2.0 (kế thừa từ upstream). Được sửa và dùng thương mại; khi phân phối
  bản đã sửa phải công bố mã nguồn các file đã sửa.
- **Quy ước khi sửa:** không đổi `node_type=zicnode` và các đường dẫn `/api/v3/server/*`
  nếu muốn giữ tương thích panel hiện tại.
- **Nhánh:** `main` — commit đầu tiên sau rebrand nên tách rõ khỏi upstream để dễ merge
  bản vá sau này.
- Tài liệu cấu hình chi tiết: `znetnode_setup_guide.md`.
