# Tự chủ phát hành ZNetNode

Tài liệu này mô tả quy trình phát hành riêng của ZNetNode: build không phụ thuộc
mạng, kho phát hành do bạn kiểm soát, cài/ cập nhật có xác minh SHA256 và tự
phục hồi nếu bản mới khởi động lỗi.

## 1. Goal Contract

- **Mục tiêu:** ZNetNode có thể build lại, đóng gói, phát hành, cài mới và cập
  nhật hoàn toàn bằng repo + hạ tầng của chủ sở hữu; không phụ thuộc API bên thứ
  ba cho khâu phát hành.
- **Trong phạm vi:**
  - Công cụ phát hành cục bộ `tools/releaser` (build cross-platform, zip, SHA256,
    manifest, bản sao script).
  - Định dạng kho phát hành tĩnh (`latest.txt`, `<version>/`, `scripts/`).
  - `script/install.sh` và `script/znetnode.sh` hỗ trợ base URL riêng, bắt buộc
    xác minh SHA256, cài theo giai đoạn và rollback binary nếu start lỗi.
  - Khóa dependency build: `vendor/` đầy đủ và geo data cố định trong
    `assets/geo/`.
  - Dọn CI: bỏ target Android lỗi, sửa nhánh mặc định, đổi tên image Docker, pin
    GitHub Actions theo commit SHA, upload release bằng `gh` CLI.
- **Ngoài phạm vi:** dựng VPS/CDN thay bạn, ký số minisign/GPG (có thể bổ sung
  sau), thay đổi wire contract với panel (`node_type=zicnode`, `/api/v3/server/*`),
  merge upstream.
- **Ràng buộc:** giữ MPL-2.0 (`LICENSE`, `NOTICE`), không đưa secret vào repo,
  panel ZicBoard vẫn là API runtime duy nhất bắt buộc.
- **Tiêu chí nghiệm thu:**
  1. `GOPROXY=off go test ./...` và `go build -mod=vendor` chạy được khi không có
     mạng (dùng module đã vendor).
  2. `tools/releaser` tạo đủ zip theo kiến trúc, `SHA256SUMS`, `manifest.json`,
     `latest.txt`, `scripts/install.sh`, `scripts/znetnode.sh`.
  3. `install.sh` từ chối gói sai checksum và không động vào bản đang chạy khi
     tải/xác minh/giải nén lỗi.
  4. Cập nhật thành công giữ nguyên `/etc/znetnode/config.json`; nếu service bản
     mới không chạy, binary + geo được phục hồi từ bản cũ.
  5. Cấu hình kho phát hành riêng được lưu lại và `znetnode update` /
     `znetnode update_shell` dùng đúng kho đó.

## 2. Kiến trúc phát hành

```text
dist/                              # serve tĩnh qua HTTPS (nginx/Caddy/S3/...)
├── latest.txt                     # phiên bản mới nhất, 1 dòng (vd: v0.1.8-own1)
├── scripts/
│   ├── install.sh                 # có thể đã bake sẵn DEFAULT_RELEASE_BASE_URL
│   ├── znetnode.sh
│   └── SHA256SUMS
└── <version>/
    ├── manifest.json              # version, commit, go version, assets + sha256
    ├── SHA256SUMS                 # chuẩn sha256sum -c
    ├── znetnode-linux-64.zip
    ├── znetnode-linux-arm64-v8a.zip
    ├── znetnode-linux-s390x.zip
    └── znetnode-windows-64.zip
```

Mỗi zip chứa: `znetnode` (hoặc `znetnode.exe`), `geoip.dat`, `geosite.dat`,
`README.md`, `LICENSE`, `NOTICE`.

Nguồn cài đặt được chọn theo thứ tự ưu tiên:

1. `--release-base-url <URL>` khi chạy `install.sh` (được ghi vào
   `/etc/znetnode/release.conf`, quyền `600`).
2. Biến môi trường `ZNETNODE_RELEASE_BASE_URL`.
3. `/etc/znetnode/release.conf`.
4. `DEFAULT_RELEASE_BASE_URL` được bake trong script (nếu phát hành bằng
   `-default-base-url`).
5. Nếu để trống: fallback GitHub Releases của `trantuan668/znetnode` (cần asset
   `.zip` + `.zip.sha256`).

## 3. Build & phát hành cục bộ

Yêu cầu: Go 1.26.x (`go.mod` ghi `go 1.26.1`) và `GOEXPERIMENT=jsonv2`.

```bash
# Kiểm tra offline (không gọi proxy/module mạng)
GOPROXY=off GOEXPERIMENT=jsonv2 go test -mod=vendor ./...

# Tạo kho phát hành, bake sẵn URL kho riêng vào install.sh/znetnode.sh
go run -mod=vendor ./tools/releaser \
  -version v0.1.8-own1 \
  -out dist \
  -default-base-url https://releases.example.com/znetnode
```

Tùy chọn hữu ích:

- `-targets linux/amd64,linux/arm64,linux/s390x,windows/amd64`: chọn target cần
  build (mặc định đúng 4 target trên).
- `-force`: ghi đè thư mục `<out>/<version>` đã tồn tại.
- Không dùng `-default-base-url` nếu muốn script trung lập, khi đó truyền
  `--release-base-url` lúc cài hoặc đặt biến môi trường.

Có thể dùng `make release-local VERSION=v0.1.8-own1 RELEASE_BASE_URL=https://...`.

## 4. Đưa lên kho phát hành riêng

Ví dụ với nginx (chỉ cần static files + HTTPS):

```nginx
server {
    listen 443 ssl http2;
    server_name releases.example.com;
    root /var/www/znetnode;          # copy nội dung dist/ vào đây
    location / {
        try_files $uri =404;
    }
}
```

Hoặc đồng bộ bằng `rsync -av --delete dist/ user@host:/var/www/znetnode/`.

Sau khi cập nhật `dist/`, cài mới bằng:

```bash
curl -fsSL https://releases.example.com/znetnode/scripts/install.sh | \
  bash -s -- --release-base-url https://releases.example.com/znetnode \
  --api-host https://panel.example.com/ --node-id 1 --api-key <SERVER_TOKEN>
```

Nếu `install.sh` đã được bake `-default-base-url`, có thể bỏ
`--release-base-url`. Các lần sau VPS tự dùng kho này cho `znetnode update`,
`znetnode install`, `znetnode update_shell`.

Có thể trỏ `config/zicboard.php` của panel (`zicnode_install_script_url`) về
`https://releases.example.com/znetnode/scripts/install.sh` để lệnh cài từ panel
cũng lấy từ kho riêng.

## 5. Luồng cài/ cập nhật an toàn

`install.sh`:

1. Xác định version (tham số hoặc `latest.txt`/GitHub latest) và tải về thư mục
   tạm, chưa đụng tới bản đang chạy.
2. Tải `SHA256SUMS` (kho riêng) hoặc `<zip>.sha256` (GitHub) và bắt buộc xác
   minh SHA256 của zip + `znetnode.sh`; thiếu/sai checksum thì dừng.
3. Giải nén, kiểm tra đủ `znetnode`, `geoip.dat`, `geosite.dat`.
4. Sao lưu binary + geo hiện có; chuẩn bị file `.new` cạnh đích.
5. Dừng service, thay binary/geo, cài service + `/usr/bin/znetnode`.
6. Giữ nguyên `/etc/znetnode/config.json` nếu đã có; nếu chưa có thì tạo theo
   tham số hoặc hỏi tương tác.
7. Start và kiểm tra trạng thái. Nếu bản mới không chạy: phục hồi binary + geo
   cũ và restart bản cũ (khi cập nhật), trả mã lỗi khác 0.

## 6. Khóa dependency build

- **Go modules:** toàn bộ dependency cần build nằm trong `vendor/` (gồm cả
  `xray-core` thay thế trong `vendor/modules.txt`). Build dùng `-mod=vendor` và
  không cần `proxy.golang.org`/GitHub. Lưu ý: `go.mod` vẫn ghi `replace` tới
  `github.com/wyx2685/xray-core` để giữ metadata; nếu sau này chạy
  `go mod tidy`/`go mod vendor` mới thì cần mạng tới module đó, còn build/phát
  hành từ repo hiện tại thì không.
- **Geo data:** `assets/geo/geoip.dat` và `assets/geo/geosite.dat` được pin kèm
  `assets/geo/SHA256SUMS`. Workflow CI và `tools/releaser` đều dùng file trong
  repo, không tải từ Loyalsoldier lúc build.
- **GitHub Actions:** các action được pin theo commit SHA. Workflow vẫn là kênh
  dự phòng (GitHub Releases) chứ không bắt buộc cho phát hành riêng.

## 7. Checklist phát hành

- [ ] `GOPROXY=off GOEXPERIMENT=jsonv2 go test -mod=vendor ./...` pass.
- [ ] `go vet -mod=vendor ./...` pass.
- [ ] Tạo release `go run -mod=vendor ./tools/releaser -version <tag> -out dist ...`.
- [ ] Kiểm tra `dist/<tag>/SHA256SUMS`, `manifest.json`, `scripts/SHA256SUMS`.
- [ ] `bash -n script/install.sh script/znetnode.sh`.
- [ ] Upload `dist/` lên kho HTTPS; kiểm tra `curl -fsSL <base>/latest.txt`.
- [ ] Cài thử trên VPS mới, rồi thử `znetnode update` và kiểm tra rollback khi
      cố tình đưa binary lỗi (trên môi trường test).
