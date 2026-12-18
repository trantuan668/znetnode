# Build go using vendored dependencies (no network required for Go modules)
FROM golang:1.26.1-alpine AS builder
WORKDIR /app
COPY . .
ENV CGO_ENABLED=0
ENV GOEXPERIMENT=jsonv2
RUN go build -mod=vendor -trimpath -v -o znetnode .

# Release
FROM alpine
RUN apk --update --no-cache add tzdata ca-certificates \
    && cp /usr/share/zoneinfo/Asia/Shanghai /etc/localtime
RUN mkdir -p /etc/znetnode /usr/local/share/xray
COPY --from=builder /app/znetnode /usr/local/bin/znetnode
COPY --from=builder /app/assets/geo/geoip.dat /usr/local/share/xray/geoip.dat
COPY --from=builder /app/assets/geo/geosite.dat /usr/local/share/xray/geosite.dat
ENTRYPOINT [ "znetnode", "server", "--config", "/etc/znetnode/config.json"]
