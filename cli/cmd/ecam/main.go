// Command ecam manages the private key for ECam and decrypts photos taken
// with the iOS app.
package main

import (
	"errors"
	"flag"
	"fmt"
	"os"
	"strings"

	"filippo.io/age"

	"github.com/adcaudill/encryptingcamera/cli/internal/decrypt"
	"github.com/adcaudill/encryptingcamera/cli/internal/fingerprint"
	"github.com/adcaudill/encryptingcamera/cli/internal/identity"
	"github.com/adcaudill/encryptingcamera/cli/internal/passphrase"
	"github.com/adcaudill/encryptingcamera/cli/internal/qrcode"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

const usage = `ecam: keys and decryption for ECam encrypted photos

Usage:
  ecam init [--identity PATH]
      Create a new key, protected by a passphrase.

  ecam key [--identity PATH] [--png FILE]
      Show the public key as a QR code to scan with the iOS app, with its
      fingerprint. --png also writes the QR code to an image file.

  ecam decrypt [--identity PATH] [--strip-metadata] --out DIR IN_DIR
      Decrypt every .age file in IN_DIR into DIR. Existing files are never
      overwritten. --strip-metadata removes EXIF (including GPS location and
      device details), XMP, and other metadata, keeping only orientation.

  ecam fingerprint RECIPIENT
      Print the fingerprint of any age public key.

  ecam version

The key is stored at %s
unless --identity is given. It is a standard passphrase-encrypted age
identity file, so stock age can also decrypt photos:
  age -d -i <identity file> photo.age > photo.jpg

When stdin is not a terminal, passphrases are read one per line from stdin.
`

func main() {
	if len(os.Args) < 2 {
		printUsage()
		os.Exit(2)
	}
	var err error
	switch cmd, args := os.Args[1], os.Args[2:]; cmd {
	case "init":
		err = cmdInit(args)
	case "key":
		err = cmdKey(args)
	case "decrypt":
		err = cmdDecrypt(args)
	case "fingerprint":
		err = cmdFingerprint(args)
	case "version", "--version":
		fmt.Println("ecam", version)
	case "help", "-h", "--help":
		printUsage()
	default:
		fmt.Fprintf(os.Stderr, "ecam: unknown command %q\n\n", cmd)
		printUsage()
		os.Exit(2)
	}
	if err != nil {
		if !errors.Is(err, flag.ErrHelp) {
			fmt.Fprintln(os.Stderr, "ecam:", err)
		}
		os.Exit(1)
	}
}

func printUsage() {
	path, err := identity.DefaultPath()
	if err != nil {
		path = "(unknown: " + err.Error() + ")"
	}
	fmt.Fprintf(os.Stderr, usage, path)
}

func newFlagSet(name string) (*flag.FlagSet, *string) {
	fs := flag.NewFlagSet("ecam "+name, flag.ContinueOnError)
	fs.Usage = printUsage
	id := fs.String("identity", "", "path to the identity file")
	return fs, id
}

func identityPath(flagValue string) (string, error) {
	if flagValue != "" {
		return flagValue, nil
	}
	return identity.DefaultPath()
}

// parseInterspersed parses flags that may appear before or after positional
// arguments (e.g. `ecam decrypt IN --out DIR`).
func parseInterspersed(fs *flag.FlagSet, args []string) ([]string, error) {
	var positional []string
	for {
		if err := fs.Parse(args); err != nil {
			return nil, err
		}
		args = fs.Args()
		if len(args) == 0 {
			return positional, nil
		}
		positional = append(positional, args[0])
		args = args[1:]
	}
}

func loadIdentity(flagValue string) (*age.X25519Identity, error) {
	path, err := identityPath(flagValue)
	if err != nil {
		return nil, err
	}
	if _, err := os.Stat(path); err != nil {
		return nil, identity.ErrNotFound
	}
	pass, err := passphrase.Read("Passphrase: ")
	if err != nil {
		return nil, err
	}
	return identity.Load(path, pass)
}

func cmdInit(args []string) error {
	fs, idFlag := newFlagSet("init")
	if err := fs.Parse(args); err != nil {
		return err
	}
	path, err := identityPath(*idFlag)
	if err != nil {
		return err
	}
	if _, err := os.Stat(path); err == nil {
		return fmt.Errorf("%w: %s", identity.ErrExists, path)
	}

	fmt.Fprintln(os.Stderr, "Choose a passphrase to protect your key. If you lose it, photos")
	fmt.Fprintln(os.Stderr, "encrypted to this key cannot be recovered.")
	pass, err := passphrase.ReadNew()
	if err != nil {
		return err
	}
	id, err := identity.Create(path, pass)
	if err != nil {
		return err
	}

	r := id.Recipient().String()
	fmt.Printf("Created key: %s\n\n", path)
	fmt.Printf("Public key:  %s\n", r)
	fmt.Printf("Fingerprint: %s\n\n", fingerprint.Of(r))
	fmt.Println("Back up this file and remember the passphrase. Next, run `ecam key`")
	fmt.Println("to show the QR code for the iOS app.")
	return nil
}

func cmdKey(args []string) error {
	fs, idFlag := newFlagSet("key")
	png := fs.String("png", "", "also write the QR code to this PNG file")
	if err := fs.Parse(args); err != nil {
		return err
	}
	id, err := loadIdentity(*idFlag)
	if err != nil {
		return err
	}
	r := id.Recipient().String()

	qr, err := qrcode.Terminal(r)
	if err != nil {
		return err
	}
	fmt.Print(qr)
	fmt.Printf("\nPublic key:  %s\n", r)
	fmt.Printf("Fingerprint: %s\n", fingerprint.Of(r))
	fmt.Println("\nScan this with the iOS app and confirm the fingerprint matches.")

	if *png != "" {
		if err := qrcode.WritePNG(r, *png); err != nil {
			return fmt.Errorf("writing PNG: %w", err)
		}
		fmt.Printf("QR code written to %s\n", *png)
	}
	return nil
}

func cmdDecrypt(args []string) error {
	fs, idFlag := newFlagSet("decrypt")
	out := fs.String("out", "", "output directory (required)")
	strip := fs.Bool("strip-metadata", false, "remove EXIF/GPS and other metadata, keeping orientation")
	positional, err := parseInterspersed(fs, args)
	if err != nil {
		return err
	}
	if len(positional) != 1 || *out == "" {
		return errors.New("usage: ecam decrypt [--identity PATH] [--strip-metadata] --out DIR IN_DIR")
	}

	id, err := loadIdentity(*idFlag)
	if err != nil {
		return err
	}
	results, err := decrypt.Run(decrypt.Options{
		InDir:         positional[0],
		OutDir:        *out,
		StripMetadata: *strip,
	}, id)
	if err != nil {
		return err
	}

	var written, skipped, failed int
	for _, r := range results {
		switch r.Status {
		case decrypt.Written:
			written++
			fmt.Printf("decrypted  %s -> %s\n", r.Source, r.Output)
		case decrypt.Skipped:
			skipped++
			fmt.Printf("exists     %s -> %s\n", r.Source, r.Output)
		case decrypt.Failed:
			failed++
			fmt.Fprintf(os.Stderr, "FAILED     %s: %v\n", r.Source, r.Err)
		}
		if r.Note != "" {
			fmt.Fprintf(os.Stderr, "note       %s: %s\n", r.Source, r.Note)
		}
	}
	fmt.Printf("\n%d decrypted, %d already present, %d failed\n", written, skipped, failed)
	if len(results) == 0 {
		fmt.Fprintf(os.Stderr, "No .age files found in %s\n", positional[0])
	}
	if failed > 0 {
		return fmt.Errorf("%d file(s) failed", failed)
	}
	return nil
}

func cmdFingerprint(args []string) error {
	if len(args) != 1 {
		return errors.New("usage: ecam fingerprint RECIPIENT")
	}
	r, err := parseRecipient(args[0])
	if err != nil {
		return err
	}
	fmt.Println(fingerprint.Of(r))
	return nil
}

// parseRecipient validates an age X25519 recipient and returns its canonical
// lowercase form, applying the same rules as the iOS app: only surrounding
// ASCII whitespace is trimmed, either all-lowercase or all-uppercase is
// accepted, and any non-ASCII character is rejected. Unicode-aware trimming
// or lowercasing would accept look-alikes such as U+212A KELVIN SIGN (which
// lowercases to 'k') or a hidden U+200B, and report the real key's fingerprint
// for them.
func parseRecipient(s string) (string, error) {
	s = strings.Trim(s, " \t\n\v\f\r")
	for i := 0; i < len(s); i++ {
		if s[i] >= 0x80 {
			return "", errors.New("invalid age public key: contains non-ASCII characters")
		}
	}
	lower := strings.Map(func(r rune) rune {
		if r >= 'A' && r <= 'Z' {
			return r + ('a' - 'A')
		}
		return r
	}, s)
	if lower != s && strings.ToUpper(s) != s {
		return "", errors.New("invalid age public key: mixed case")
	}
	r, err := age.ParseX25519Recipient(lower)
	if err != nil {
		return "", fmt.Errorf("invalid age public key: %w", err)
	}
	return r.String(), nil
}
