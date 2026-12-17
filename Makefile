GO ?= go
VERSION ?= dev
LDFLAGS := -s -w -buildid= -X 'github.com/trantuan668/znetnode/cmd.version=$(VERSION)'
export GOEXPERIMENT := jsonv2

.PHONY: build build-all test vet clean

build:
	$(GO) build -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode .

build-all:
	CGO_ENABLED=0 GOOS=linux   GOARCH=amd64 $(GO) build -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-linux-amd64 .
	CGO_ENABLED=0 GOOS=linux   GOARCH=arm64 $(GO) build -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-linux-arm64 .
	CGO_ENABLED=0 GOOS=windows GOARCH=amd64 $(GO) build -trimpath -ldflags "$(LDFLAGS)" -o build/znetnode-windows-amd64.exe .

test:
	$(GO) test ./...

vet:
	$(GO) vet ./...

clean:
	rm -rf build
