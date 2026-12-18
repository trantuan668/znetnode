# Pinned geo data

`geoip.dat` and `geosite.dat` are pinned here so releases build reproducibly and
do not download from a third-party endpoint at build time.

- Origin: `Loyalsoldier/v2ray-rules-dat` (`release` branch), as bundled with the
  upstream ZicNode 0.1.7 release artifact.
- Checksums: see `SHA256SUMS` in this directory.
- Used by: `tools/releaser` (local/mirror release) and
  `.github/workflows/release.yml` (GitHub Releases fallback).
- To update intentionally: replace both files, regenerate `SHA256SUMS`, review
  the diff, and release a new version. Geo data remains subject to its upstream
  license/attribution terms.
