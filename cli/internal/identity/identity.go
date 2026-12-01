// Package identity creates and loads the user's age identity (private key).
//
// The identity is stored as a standard age-keygen style identity file,
// encrypted with a passphrase (age scrypt). This is the same format the age
// CLI accepts for passphrase-protected identities, so stock age can use it
// directly:
//
//	age -d -i identity.age photo.age > photo.jpg
package identity

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"
	"unicode/utf8"

	"filippo.io/age"
)

const fileName = "identity.age"

// MinPassphraseLength is the shortest passphrase Create accepts, in
// characters. The passphrase is all that protects every photo if the key
// file is taken, so the minimum is set with offline guessing by a
// well-resourced adversary in mind. Existing identities with shorter
// passphrases still load.
const MinPassphraseLength = 12

var (
	ErrExists           = errors.New("an identity already exists at this path")
	ErrNotFound         = errors.New("no identity found; run `ecam init` first")
	ErrWrongPassphrase  = errors.New("incorrect passphrase")
	ErrShortPassphrase  = fmt.Errorf("passphrase must be at least %d characters", MinPassphraseLength)
	ErrUnexpectedFormat = errors.New("identity file does not contain exactly one X25519 identity")
)

// DefaultPath returns the per-user identity location: the OS config
// directory (e.g. ~/Library/Application Support on macOS, %AppData% on
// Windows, ~/.config on Linux) plus ecam/identity.age.
func DefaultPath() (string, error) {
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "ecam", fileName), nil
}

// Create generates a new X25519 identity, encrypts it with passphrase, and
// writes it to path with owner-only permissions. It never overwrites an
// existing file.
func Create(path, passphrase string) (*age.X25519Identity, error) {
	if utf8.RuneCountInString(passphrase) < MinPassphraseLength {
		return nil, ErrShortPassphrase
	}
	if _, err := os.Stat(path); err == nil {
		return nil, ErrExists
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}

	id, err := age.GenerateX25519Identity()
	if err != nil {
		return nil, err
	}
	recipient, err := age.NewScryptRecipient(passphrase)
	if err != nil {
		return nil, err
	}

	var buf bytes.Buffer
	w, err := age.Encrypt(&buf, recipient)
	if err != nil {
		return nil, err
	}
	fmt.Fprintf(w, "# created: %s\n", time.Now().UTC().Format(time.RFC3339))
	fmt.Fprintf(w, "# public key: %s\n", id.Recipient())
	fmt.Fprintf(w, "%s\n", id)
	if err := w.Close(); err != nil {
		return nil, err
	}

	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		if errors.Is(err, os.ErrExist) {
			return nil, ErrExists
		}
		return nil, err
	}
	if _, err := f.Write(buf.Bytes()); err != nil {
		f.Close()
		os.Remove(path)
		return nil, err
	}
	if err := f.Close(); err != nil {
		os.Remove(path)
		return nil, err
	}
	return id, nil
}

// Load decrypts the identity file at path with passphrase.
func Load(path, passphrase string) (*age.X25519Identity, error) {
	f, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, ErrNotFound
	} else if err != nil {
		return nil, err
	}
	defer f.Close()

	scrypt, err := age.NewScryptIdentity(passphrase)
	if err != nil {
		return nil, err
	}
	r, err := age.Decrypt(f, scrypt)
	if err != nil {
		var noMatch *age.NoIdentityMatchError
		if errors.As(err, &noMatch) {
			return nil, ErrWrongPassphrase
		}
		return nil, fmt.Errorf("reading identity: %w", err)
	}
	plaintext, err := io.ReadAll(r)
	if err != nil {
		return nil, fmt.Errorf("reading identity: %w", err)
	}

	ids, err := age.ParseIdentities(bytes.NewReader(plaintext))
	if err != nil || len(ids) != 1 {
		return nil, ErrUnexpectedFormat
	}
	id, ok := ids[0].(*age.X25519Identity)
	if !ok {
		return nil, ErrUnexpectedFormat
	}
	return id, nil
}
