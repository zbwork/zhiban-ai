//go:build !windows

package detect

// ManagedEmployeeCLI is only needed for the Windows installer's batch launcher.
func ManagedEmployeeCLI(home, vendor string) (string, bool) { return "", false }
