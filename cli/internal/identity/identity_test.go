package identity

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

const pass = "correct horse battery staple"

func TestCreateAndLoad(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sub", "identity.age")
	created, err := Create(path, pass)
	if err != nil {
		t.Fatal(err)
	}
	loaded, err := Load(path, pass)
	if err != nil {
		t.Fatal(err)
	}
	if loaded.String() != created.String() {
		t.Fatal("loaded identity differs from created identity")
	}

	if runtime.GOOS != "windows" {
		info, _ := os.Stat(path)
		if perm := info.Mode().Perm(); perm != 0o600 {
			t.Errorf("identity file mode = %o, want 600", perm)
		}
	}
	raw, _ := os.ReadFile(path)
	if strings.Contains(string(raw), "AGE-SECRET-KEY") {
		t.Error("identity file contains the secret key in plaintext")
	}
}

func TestWrongPassphrase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "identity.age")
	if _, err := Create(path, pass); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path, "wrong passphrase"); !errors.Is(err, ErrWrongPassphrase) {
		t.Fatalf("err = %v, want ErrWrongPassphrase", err)
	}
}

func TestNeverOverwrites(t *testing.T) {
	path := filepath.Join(t.TempDir(), "identity.age")
	first, err := Create(path, pass)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Create(path, pass); !errors.Is(err, ErrExists) {
		t.Fatalf("second Create err = %v, want ErrExists", err)
	}
	loaded, _ := Load(path, pass)
	if loaded.String() != first.String() {
		t.Fatal("identity was replaced")
	}
}

func TestShortPassphrase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "identity.age")
	// 11 characters, and 11 multi-byte characters (22 bytes): both too short.
	for _, p := range []string{"elevenchars", "ééééééééééé"} {
		if _, err := Create(path, p); !errors.Is(err, ErrShortPassphrase) {
			t.Fatalf("Create(%q): err = %v, want ErrShortPassphrase", p, err)
		}
	}
	if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("file was created despite the error")
	}
}

func TestNotFound(t *testing.T) {
	if _, err := Load(filepath.Join(t.TempDir(), "missing.age"), pass); !errors.Is(err, ErrNotFound) {
		t.Fatalf("err = %v, want ErrNotFound", err)
	}
}

// The identity file must stay usable with stock age (`age -d -i identity.age`).
// age reads the passphrase from the terminal, so this checks the file is
// recognized as a passphrase-protected identity; a full round trip with the
// CLI is covered by cli/Scripts/e2e.sh.
func TestRecognizedByAgeCLI(t *testing.T) {
	agePath, err := exec.LookPath("age")
	if err != nil {
		t.Skip("age CLI not installed")
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "identity.age")
	id, err := Create(path, pass)
	if err != nil {
		t.Fatal(err)
	}
	// age only reads identities once it has a valid ciphertext to decrypt.
	msg := filepath.Join(dir, "msg.age")
	enc := exec.Command(agePath, "-r", id.Recipient().String(), "-o", msg)
	enc.Stdin = strings.NewReader("hello")
	if out, err := enc.CombinedOutput(); err != nil {
		t.Fatalf("age encrypt: %v: %s", err, out)
	}

	// With no terminal, age stops at the passphrase prompt for the identity
	// file. That shows it recognized the format; a wrong format fails earlier
	// with a parse error instead.
	dec := exec.Command(agePath, "-d", "-i", path, msg)
	dec.Stdin = strings.NewReader("")
	out, _ := dec.CombinedOutput()
	if !strings.Contains(string(out), "decrypt identity file") || !strings.Contains(string(out), "passphrase") {
		t.Fatalf("age did not treat the file as a passphrase-protected identity: %s", out)
	}
}
