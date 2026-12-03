package detect

import (
	"bytes"
	"crypto/sha256"
	"io"
	"os"
	"path/filepath"
)

// Windows can deny execution directly inside the MSIX. Codex Desktop extracts
// its runtime into LocalAppData. Match the executable to the registered package
// so stale versions left by an update cannot supply another model catalogue.
func CodexCatalogRuntime(packageRoot, cache string) (string, bool) {
	bundled := filepath.Join(packageRoot, "app", "resources", "codex.exe")
	info, err := os.Stat(bundled)
	if err != nil || !info.Mode().IsRegular() {
		return "", false
	}
	candidates, _ := filepath.Glob(filepath.Join(cache, "OpenAI", "Codex", "bin", "*", "codex.exe"))
	var expected []byte
	for _, candidate := range candidates {
		fi, err := os.Stat(candidate)
		if err != nil || !fi.Mode().IsRegular() || fi.Size() != info.Size() {
			continue
		}
		if os.SameFile(info, fi) {
			return candidate, true
		}
		if expected == nil {
			expected = fileDigest(bundled)
			if expected == nil {
				break
			}
		}
		if actual := fileDigest(candidate); actual != nil && bytes.Equal(expected, actual) {
			return candidate, true
		}
	}
	return "", false
}

func fileDigest(path string) []byte {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return nil
	}
	return h.Sum(nil)
}
