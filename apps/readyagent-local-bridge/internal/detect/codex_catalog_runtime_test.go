package detect

import (
	"os"
	"path/filepath"
	"testing"
)

func TestCodexCatalogRuntimeMatchesRegisteredPackage(t *testing.T) {
	root, cache := t.TempDir(), t.TempDir()
	write := func(path, content string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write(filepath.Join(root, "app", "resources", "codex.exe"), "current")
	bin := filepath.Join(cache, "OpenAI", "Codex", "bin")
	write(filepath.Join(bin, "older", "codex.exe"), "expired")
	if path, ok := CodexCatalogRuntime(root, cache); ok {
		t.Fatalf("picked stale executable %q", path)
	}
	current := filepath.Join(bin, "release", "codex.exe")
	write(current, "current")
	if path, ok := CodexCatalogRuntime(root, cache); !ok || path != current {
		t.Fatalf("expected %q, got %q", current, path)
	}
}
