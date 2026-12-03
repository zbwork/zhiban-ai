//go:build windows

package detect

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

func (d *WindowsDiscoverer) discoverWorkBuddy() ([]Candidate, error) {
	var candidates []Candidate
	for _, root := range []string{filepath.Join(d.LocalAppData, "Programs"), os.Getenv("ProgramFiles")} {
		if !filepath.IsAbs(root) {
			continue
		}
		path := filepath.Join(root, "WorkBuddy", "WorkBuddy.exe")
		info, err := os.Lstat(path)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return nil, err
		}
		real, err := filepath.EvalSymlinks(path)
		if err != nil || !info.Mode().IsRegular() || !strings.EqualFold(real, path) {
			return nil, ErrUntrustedSearchPath
		}
		candidates = append(candidates, Candidate{Path: path, RealPath: real, Source: SourceOfficial})
	}
	return candidates, nil
}

// WorkBuddy ships a signed Win32 executable, not an MSIX package.
func probeWorkBuddy(ctx context.Context, path string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	const script = `$ErrorActionPreference='Stop'
$env:PSModulePath=$PSHOME+'\Modules'
$p=$env:READYAGENT_WORKBUDDY_PROBE
$s=Get-AuthenticodeSignature -LiteralPath $p
if ($s.Status -ne 'Valid' -or $s.SignerCertificate.Subject -notmatch '(?i)(?:^|,\s*)O="?(?:Tencent (?:Technology \(Shenzhen\)|Technology|Computer Systems)(?: Company)? Limited|Shenzhen Tencent Computer Systems Company Limited|腾讯科技（深圳）有限公司|深圳市腾讯计算机系统有限公司)"?(?:,|$)') { exit 1 }
$v=(Get-Item -LiteralPath $p).VersionInfo
if ($v.ProductName -notmatch 'WorkBuddy') { exit 1 }
$v.ProductVersion`
	shell := filepath.Join(windowsEnv("SystemRoot", `C:\Windows`), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
	command := exec.CommandContext(ctx, shell, "-NoProfile", "-NonInteractive", "-Command", script)
	command.Env = append(os.Environ(), "READYAGENT_WORKBUDDY_PROBE="+path)
	output, err := command.Output()
	if err != nil {
		return "", ErrProbeFailed
	}
	version := strings.TrimSpace(string(output))
	if !bundleVersionPattern.MatchString(version) {
		return "", ErrVersionUnrecognized
	}
	// Electron's Windows version resource pads 5.11.3 to 5.11.3.0.
	if strings.Count(version, ".") == 3 {
		version = strings.TrimSuffix(version, ".0")
	}
	return version, nil
}
