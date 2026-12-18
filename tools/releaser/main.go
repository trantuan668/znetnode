// Command releaser builds a self-contained ZNetNode release tree that can be
// served from any static HTTPS host (nginx, Caddy, S3, GitHub Pages, ...).
//
// Layout written under -out:
//
//	latest.txt
//	<version>/SHA256SUMS
//	<version>/manifest.json
//	<version>/znetnode-<asset>.zip
//	scripts/install.sh
//	scripts/znetnode.sh
//	scripts/SHA256SUMS
//
// The build uses only vendored Go dependencies (go build -mod=vendor) and
// geo data pinned in assets/geo, so it works offline once the repo is cloned.
package main

import (
	"archive/zip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	modulePath         = "github.com/trantuan668/znetnode"
	defaultTargetsFlag = "linux/amd64,linux/arm64,linux/s390x,windows/amd64"
	defaultBaseURLMark = `DEFAULT_RELEASE_BASE_URL=""`
)

type target struct {
	Key        string
	GOOS       string
	GOARCH     string
	Asset      string
	BinaryName string
}

var defaultTargets = map[string]target{
	"linux/amd64":   {Key: "linux/amd64", GOOS: "linux", GOARCH: "amd64", Asset: "linux-64", BinaryName: "znetnode"},
	"linux/arm64":   {Key: "linux/arm64", GOOS: "linux", GOARCH: "arm64", Asset: "linux-arm64-v8a", BinaryName: "znetnode"},
	"linux/s390x":   {Key: "linux/s390x", GOOS: "linux", GOARCH: "s390x", Asset: "linux-s390x", BinaryName: "znetnode"},
	"windows/amd64": {Key: "windows/amd64", GOOS: "windows", GOARCH: "amd64", Asset: "windows-64", BinaryName: "znetnode.exe"},
}

type manifestAsset struct {
	Target string `json:"target"`
	Asset  string `json:"asset"`
	SHA256 string `json:"sha256"`
}

type manifest struct {
	Version    string          `json:"version"`
	Commit     string          `json:"commit,omitempty"`
	GoVersion  string          `json:"go_version,omitempty"`
	BuiltAt    string          `json:"built_at"`
	DefaultURL string          `json:"default_release_base_url,omitempty"`
	Assets     []manifestAsset `json:"assets"`
}

var versionPattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9._-]*$`)

func validateVersion(version string) error {
	if version == "" {
		return errors.New("version is required (for example -version v0.1.8-own1)")
	}
	if !versionPattern.MatchString(version) || strings.Contains(version, "..") {
		return fmt.Errorf("invalid version %q: use only letters, digits, dot, underscore and hyphen", version)
	}
	return nil
}

func parseTargets(raw string) ([]target, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		raw = defaultTargetsFlag
	}
	seen := make(map[string]bool)
	var out []target
	for _, part := range strings.Split(raw, ",") {
		key := strings.TrimSpace(part)
		if key == "" {
			continue
		}
		t, ok := defaultTargets[key]
		if !ok {
			return nil, fmt.Errorf("unsupported target %q (supported: %s)", key, supportedTargets())
		}
		if seen[key] {
			return nil, fmt.Errorf("duplicate target %q", key)
		}
		seen[key] = true
		out = append(out, t)
	}
	if len(out) == 0 {
		return nil, errors.New("at least one target is required")
	}
	return out, nil
}

func supportedTargets() string {
	keys := make([]string, 0, len(defaultTargets))
	for key := range defaultTargets {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return strings.Join(keys, ", ")
}

func validateBaseURL(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", nil
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", fmt.Errorf("invalid base URL: %w", err)
	}
	if (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return "", errors.New("base URL must be an absolute http(s) URL")
	}
	if strings.ContainsAny(raw, "\"'`$\\ \t\r\n") {
		return "", errors.New("base URL contains characters unsafe for shell scripts")
	}
	return strings.TrimRight(raw, "/"), nil
}

func sha256File(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func copyFile(src, dst string, mode os.FileMode) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return err
	}
	out, err := os.OpenFile(dst, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, mode)
	if err != nil {
		return err
	}
	_, copyErr := io.Copy(out, in)
	closeErr := out.Close()
	if copyErr != nil {
		return copyErr
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Chmod(dst, mode)
}

func writeFile(path string, data []byte, mode os.FileMode) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(path, data, mode); err != nil {
		return err
	}
	return os.Chmod(path, mode)
}

func writeSHA256SUMS(path string, hashes map[string]string, mode os.FileMode) error {
	names := make([]string, 0, len(hashes))
	for name := range hashes {
		names = append(names, name)
	}
	sort.Strings(names)
	var b strings.Builder
	for _, name := range names {
		fmt.Fprintf(&b, "%s  %s\n", hashes[name], name)
	}
	return writeFile(path, []byte(b.String()), mode)
}

func renderScript(src, dst, defaultBaseURL string) error {
	data, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	content := strings.ReplaceAll(string(data), "\r\n", "\n")
	if defaultBaseURL != "" {
		if strings.Count(content, defaultBaseURLMark) != 1 {
			return fmt.Errorf("%s must contain %s exactly once", src, defaultBaseURLMark)
		}
		content = strings.Replace(content, defaultBaseURLMark, `DEFAULT_RELEASE_BASE_URL="`+defaultBaseURL+`"`, 1)
	}
	return writeFile(dst, []byte(content), 0o755)
}

func overriddenEnv(base []string, overrides map[string]string) []string {
	keys := make(map[string]bool, len(overrides))
	for key := range overrides {
		keys[key] = true
	}
	out := make([]string, 0, len(base)+len(overrides))
	for _, entry := range base {
		name := entry
		if i := strings.IndexByte(entry, '='); i >= 0 {
			name = entry[:i]
		}
		if !keys[strings.ToUpper(name)] {
			out = append(out, entry)
		}
	}
	names := make([]string, 0, len(overrides))
	for key := range overrides {
		names = append(names, key)
	}
	sort.Strings(names)
	for _, key := range names {
		out = append(out, key+"="+overrides[key])
	}
	return out
}

func buildBinary(repoRoot, goBin string, t target, version, outPath string) error {
	ldflags := fmt.Sprintf("-s -w -buildid= -X %s/cmd.version=%s", modulePath, version)
	cmd := exec.Command(goBin, "build", "-mod=vendor", "-trimpath", "-ldflags", ldflags, "-o", outPath, ".")
	cmd.Dir = repoRoot
	cmd.Env = overriddenEnv(os.Environ(), map[string]string{
		"GOOS":         t.GOOS,
		"GOARCH":       t.GOARCH,
		"CGO_ENABLED":  "0",
		"GOEXPERIMENT": "jsonv2",
		"GOTOOLCHAIN":  "local",
		"GOFLAGS":      "",
		"GOWORK":       "off",
	})
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("build %s: %w", t.Key, err)
	}
	return nil
}

type zipEntry struct {
	Name string
	Path string
	Mode os.FileMode
}

func createZip(dst string, entries []zipEntry) error {
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return err
	}
	tmp := dst + ".tmp"
	f, err := os.Create(tmp)
	if err != nil {
		return err
	}
	zw := zip.NewWriter(f)
	fixedTime := time.Date(2020, 1, 1, 0, 0, 0, 0, time.UTC)
	for _, entry := range entries {
		hdr := &zip.FileHeader{
			Name:     entry.Name,
			Method:   zip.Deflate,
			Modified: fixedTime,
		}
		hdr.SetMode(entry.Mode)
		w, err := zw.CreateHeader(hdr)
		if err != nil {
			zw.Close()
			f.Close()
			os.Remove(tmp)
			return err
		}
		in, err := os.Open(entry.Path)
		if err != nil {
			zw.Close()
			f.Close()
			os.Remove(tmp)
			return err
		}
		_, copyErr := io.Copy(w, in)
		in.Close()
		if copyErr != nil {
			zw.Close()
			f.Close()
			os.Remove(tmp)
			return copyErr
		}
	}
	if err := zw.Close(); err != nil {
		f.Close()
		os.Remove(tmp)
		return err
	}
	if err := f.Close(); err != nil {
		os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, dst)
}

func packageTarget(repoRoot, stageRoot, versionDir string, t target, binPath string) (manifestAsset, error) {
	stage := filepath.Join(stageRoot, t.Asset)
	if err := os.RemoveAll(stage); err != nil {
		return manifestAsset{}, err
	}
	if err := os.MkdirAll(stage, 0o755); err != nil {
		return manifestAsset{}, err
	}
	entries := []zipEntry{}

	binaryDst := filepath.Join(stage, t.BinaryName)
	if err := copyFile(binPath, binaryDst, 0o755); err != nil {
		return manifestAsset{}, err
	}
	entries = append(entries, zipEntry{Name: t.BinaryName, Path: binaryDst, Mode: 0o755})

	for _, name := range []string{"README.md", "LICENSE", "NOTICE"} {
		src := filepath.Join(repoRoot, name)
		dst := filepath.Join(stage, name)
		if err := copyFile(src, dst, 0o644); err != nil {
			return manifestAsset{}, fmt.Errorf("copy %s: %w", name, err)
		}
		entries = append(entries, zipEntry{Name: name, Path: dst, Mode: 0o644})
	}
	for _, name := range []string{"geoip.dat", "geosite.dat"} {
		src := filepath.Join(repoRoot, "assets", "geo", name)
		dst := filepath.Join(stage, name)
		if err := copyFile(src, dst, 0o644); err != nil {
			return manifestAsset{}, fmt.Errorf("copy pinned %s: %w", name, err)
		}
		entries = append(entries, zipEntry{Name: name, Path: dst, Mode: 0o644})
	}
	sort.Slice(entries, func(i, j int) bool { return entries[i].Name < entries[j].Name })

	assetName := "znetnode-" + t.Asset + ".zip"
	zipPath := filepath.Join(versionDir, assetName)
	if err := createZip(zipPath, entries); err != nil {
		return manifestAsset{}, err
	}
	sum, err := sha256File(zipPath)
	if err != nil {
		return manifestAsset{}, err
	}
	return manifestAsset{Target: t.Key, Asset: assetName, SHA256: sum}, nil
}

func gitCommit(repoRoot string) string {
	cmd := exec.Command("git", "-C", repoRoot, "rev-parse", "HEAD")
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func goVersion(goBin, repoRoot string) string {
	cmd := exec.Command(goBin, "env", "GOVERSION")
	cmd.Dir = repoRoot
	cmd.Env = overriddenEnv(os.Environ(), map[string]string{"GOTOOLCHAIN": "local"})
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func run(args []string) error {
	fs := flag.NewFlagSet("releaser", flag.ContinueOnError)
	versionFlag := fs.String("version", "", "release version/tag, for example v0.1.8-own1")
	outFlag := fs.String("out", "dist", "output directory for the release tree")
	targetsFlag := fs.String("targets", defaultTargetsFlag, "comma-separated targets from: "+supportedTargets())
	baseURLFlag := fs.String("default-base-url", "", "bake this public release base URL into copied install.sh/znetnode.sh")
	goFlag := fs.String("go", "go", "Go binary used to build the server")
	forceFlag := fs.Bool("force", false, "replace an existing output directory for this version")
	if err := fs.Parse(args); err != nil {
		return err
	}

	version := strings.TrimSpace(*versionFlag)
	if err := validateVersion(version); err != nil {
		return err
	}
	defaultBaseURL, err := validateBaseURL(*baseURLFlag)
	if err != nil {
		return err
	}
	targets, err := parseTargets(*targetsFlag)
	if err != nil {
		return err
	}

	repoRoot, err := os.Getwd()
	if err != nil {
		return err
	}
	for _, required := range []string{
		"go.mod",
		filepath.Join("vendor", "modules.txt"),
		filepath.Join("assets", "geo", "geoip.dat"),
		filepath.Join("assets", "geo", "geosite.dat"),
		filepath.Join("script", "install.sh"),
		filepath.Join("script", "znetnode.sh"),
	} {
		if _, err := os.Stat(filepath.Join(repoRoot, required)); err != nil {
			return fmt.Errorf("run from the ZNetNode repository root: missing %s", required)
		}
	}

	goBin, err := exec.LookPath(*goFlag)
	if err != nil {
		return fmt.Errorf("find Go binary %q: %w", *goFlag, err)
	}

	outDir, err := filepath.Abs(*outFlag)
	if err != nil {
		return err
	}
	versionDir := filepath.Join(outDir, version)
	if _, err := os.Stat(versionDir); err == nil {
		if !*forceFlag {
			return fmt.Errorf("output %s already exists (use -force to replace)", versionDir)
		}
		if err := os.RemoveAll(versionDir); err != nil {
			return err
		}
	}
	if err := os.MkdirAll(versionDir, 0o755); err != nil {
		return err
	}

	tmpRoot, err := os.MkdirTemp("", "znetnode-release-*")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmpRoot)

	hashes := make(map[string]string)
	assets := make([]manifestAsset, 0, len(targets))
	for _, t := range targets {
		fmt.Printf("==> building %s (%s)\n", t.Key, t.Asset)
		binPath := filepath.Join(tmpRoot, "bin", t.Asset, t.BinaryName)
		if err := os.MkdirAll(filepath.Dir(binPath), 0o755); err != nil {
			return err
		}
		if err := buildBinary(repoRoot, goBin, t, version, binPath); err != nil {
			return err
		}
		asset, err := packageTarget(repoRoot, filepath.Join(tmpRoot, "stage"), versionDir, t, binPath)
		if err != nil {
			return err
		}
		hashes[asset.Asset] = asset.SHA256
		assets = append(assets, asset)
		fmt.Printf("    %s  %s\n", asset.SHA256, asset.Asset)
	}

	if err := writeSHA256SUMS(filepath.Join(versionDir, "SHA256SUMS"), hashes, 0o644); err != nil {
		return err
	}

	scriptsDir := filepath.Join(outDir, "scripts")
	if err := os.MkdirAll(scriptsDir, 0o755); err != nil {
		return err
	}
	scriptHashes := make(map[string]string)
	for _, name := range []string{"install.sh", "znetnode.sh"} {
		src := filepath.Join(repoRoot, "script", name)
		dst := filepath.Join(scriptsDir, name)
		if err := renderScript(src, dst, defaultBaseURL); err != nil {
			return err
		}
		sum, err := sha256File(dst)
		if err != nil {
			return err
		}
		scriptHashes[name] = sum
	}
	if err := writeSHA256SUMS(filepath.Join(scriptsDir, "SHA256SUMS"), scriptHashes, 0o644); err != nil {
		return err
	}

	m := manifest{
		Version:    version,
		Commit:     gitCommit(repoRoot),
		GoVersion:  goVersion(goBin, repoRoot),
		BuiltAt:    time.Now().UTC().Format(time.RFC3339),
		DefaultURL: defaultBaseURL,
		Assets:     assets,
	}
	manifestData, err := json.MarshalIndent(m, "", "  ")
	if err != nil {
		return err
	}
	manifestData = append(manifestData, '\n')
	if err := writeFile(filepath.Join(versionDir, "manifest.json"), manifestData, 0o644); err != nil {
		return err
	}
	if err := writeFile(filepath.Join(outDir, "latest.txt"), []byte(version+"\n"), 0o644); err != nil {
		return err
	}

	fmt.Printf("\nRelease %s written to %s\n", version, outDir)
	fmt.Printf("Serve the contents of %s over HTTPS; install with:\n", outDir)
	fmt.Printf("  curl -fsSL <base-url>/scripts/install.sh | bash -s -- --release-base-url <base-url> --api-host ... --node-id ... --api-key ...\n")
	return nil
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "releaser:", err)
		os.Exit(1)
	}
}
