package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestValidateVersion(t *testing.T) {
	for _, ok := range []string{"v0.1.8-own1", "0.1.7", "v1.2.3_rc1"} {
		if err := validateVersion(ok); err != nil {
			t.Errorf("validateVersion(%q) unexpected error: %v", ok, err)
		}
	}
	for _, bad := range []string{"", "../evil", "v1/2", "v1 2", "v1..2", "-v1"} {
		if err := validateVersion(bad); err == nil {
			t.Errorf("validateVersion(%q) expected error", bad)
		}
	}
}

func TestParseTargets(t *testing.T) {
	targets, err := parseTargets("linux/amd64,linux/arm64")
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if len(targets) != 2 || targets[0].Asset != "linux-64" || targets[1].Asset != "linux-arm64-v8a" {
		t.Fatalf("unexpected targets: %+v", targets)
	}
	if _, err := parseTargets("android/arm64"); err == nil {
		t.Fatal("expected unsupported target error")
	}
	if _, err := parseTargets("linux/amd64,linux/amd64"); err == nil {
		t.Fatal("expected duplicate target error")
	}
}

func TestValidateBaseURL(t *testing.T) {
	got, err := validateBaseURL("https://releases.example.com/znetnode/")
	if err != nil || got != "https://releases.example.com/znetnode" {
		t.Fatalf("got %q, err %v", got, err)
	}
	for _, bad := range []string{"ftp://example.com", "/relative", "https://example.com/$evil", "https://example.com/a b"} {
		if _, err := validateBaseURL(bad); err == nil {
			t.Errorf("validateBaseURL(%q) expected error", bad)
		}
	}
}

func TestRenderScript(t *testing.T) {
	dir := t.TempDir()
	src := filepath.Join(dir, "src.sh")
	dst := filepath.Join(dir, "dst.sh")
	if err := os.WriteFile(src, []byte("#!/bin/bash\r\nDEFAULT_RELEASE_BASE_URL=\"\"\r\necho ok\r\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := renderScript(src, dst, "https://mirror.example/znetnode"); err != nil {
		t.Fatalf("renderScript: %v", err)
	}
	data, err := os.ReadFile(dst)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	if strings.Contains(text, "\r") {
		t.Fatal("expected LF line endings")
	}
	if !strings.Contains(text, `DEFAULT_RELEASE_BASE_URL="https://mirror.example/znetnode"`) {
		t.Fatalf("base URL not rendered: %q", text)
	}
}

func TestOverriddenEnv(t *testing.T) {
	env := overriddenEnv([]string{"PATH=C:\\x", "GOOS=windows", "goos=old"}, map[string]string{"GOOS": "linux", "CGO_ENABLED": "0"})
	joined := strings.Join(env, "\n")
	if strings.Contains(joined, "GOOS=windows") || strings.Contains(joined, "goos=old") {
		t.Fatalf("old GOOS not removed: %v", env)
	}
	if !strings.Contains(joined, "GOOS=linux") || !strings.Contains(joined, "CGO_ENABLED=0") {
		t.Fatalf("overrides missing: %v", env)
	}
}
