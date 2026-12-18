GO ?= go
VERSION ?= dev
LDFLAGS := -s -w -buildid= -X 'github.com/trantuan668/znetnode/cmd.version=$(VERSION)'
export GOEXPERIMENT := jsonv2

.PHONY: build build-all test vet clean release-local

build:
	$(GO) build -mod=vendor -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode .

build-all:
	CGO_ENABLED=0 GOOS=linux   GOARCH=amd64 $(GO) build -mod=vendor -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-linux-amd64 .
	CGO_ENABLED=0 GOOS=linux   GOARCH=arm64 $(GO) build -mod=vendor -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-linux-arm64 .
	CGO_ENABLED=0 GOOS=windows GOARCH=amd64 $(GO) build -mod=vendor -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-windows-amd64.exe .

test:
	$(GO) test -mod=vendor ./...

vet:
	$(GO) vet -mod=vendor ./...

release-local:
	@if [ -z "$(VERSION)" ] || [ "$(VERSION)" = "dev" ]; then echo "Usage: make release-local VERSION=v0.1.8-own1 [RELEASE_BASE_URL=https://releases.example.com/znetnode]"; exit 1; fi
	$(GO) run -mod=vendor ./tools/releaser -version "$(VERSION)" -out dist -force $(if $(RELEASE_BASE_URL),-default-base-url "$(RELEASE_BASE_URL)")

clean:
	rm -rf build dist
