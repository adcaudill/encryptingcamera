// Package decrypt decrypts a folder of captures produced by the iOS app.
package decrypt

import (
	"bytes"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"filippo.io/age"

	"github.com/adcaudill/encryptingcamera/cli/internal/jpegmeta"
)

// MaxCiphertextSize bounds how much of a single file is read into memory.
// Photos are a few MB; this only guards against something unexpected.
const MaxCiphertextSize = 256 << 20

type Options struct {
	InDir         string
	OutDir        string
	StripMetadata bool
	// ExpectedRecipients is how many keys each file should be encrypted to
	// (the number of keys set up in the iOS app). Files encrypted to more are
	// flagged: someone may have added a key to the phone. Values below 1 are
	// treated as 1.
	ExpectedRecipients int
}

type Status int

const (
	Written Status = iota
	Skipped        // identical output already exists (e.g. a re-run)
	Failed
)

type Result struct {
	Source string
	Output string
	Status Status
	Err    error
	// Recipients is the number of keys the file is encrypted to, counted
	// from its authenticated header. Set only when decryption succeeded.
	Recipients int
	// ExtraRecipients is set when Recipients exceeds
	// Options.ExpectedRecipients. The file is still decrypted.
	ExtraRecipients bool
}

// Run decrypts every .age file directly inside opts.InDir into opts.OutDir.
// One file failing does not stop the others.
//
// Output names are "<capture time>_<source name>.jpg" when the JPEG has an
// EXIF capture time, else "<source name>.jpg" (".bin" for non-JPEG content).
// Names are deterministic, so re-running over the same input skips files
// already decrypted. Existing files are never overwritten.
//
// With StripMetadata, each output is instead named with a fresh random UUID,
// so the name reveals neither the capture time nor the source file (whose
// name matches the ciphertext anyone along the transport may have seen).
// Re-running therefore writes new copies. Non-JPEG content fails, since its
// metadata can't be removed.
func Run(opts Options, identity age.Identity) ([]Result, error) {
	entries, err := os.ReadDir(opts.InDir)
	if err != nil {
		return nil, err
	}
	var sources []string
	for _, e := range entries {
		if e.Type().IsRegular() && strings.EqualFold(filepath.Ext(e.Name()), ".age") {
			sources = append(sources, filepath.Join(opts.InDir, e.Name()))
		}
	}
	sort.Strings(sources)

	if err := os.MkdirAll(opts.OutDir, 0o700); err != nil {
		return nil, err
	}

	results := make([]Result, 0, len(sources))
	for _, src := range sources {
		results = append(results, decryptOne(src, opts, identity))
	}
	return results, nil
}

func decryptOne(src string, opts Options, identity age.Identity) Result {
	res := Result{Source: src, Status: Failed}

	counter := &countingIdentity{Identity: identity}
	plaintext, err := decryptFile(src, counter)
	if err != nil {
		res.Err = err
		return res
	}
	res.Recipients = counter.stanzas
	res.ExtraRecipients = counter.stanzas > max(opts.ExpectedRecipients, 1)

	var name string
	switch {
	case opts.StripMetadata && !jpegmeta.IsJPEG(plaintext):
		// Never put a file whose metadata wasn't removed into an output
		// directory the user expects to be clean.
		res.Err = errors.New("not a JPEG, so its metadata can't be stripped; not written (decrypt it without --strip-metadata)")
		return res
	case opts.StripMetadata:
		stripped, err := jpegmeta.Strip(plaintext)
		if err != nil {
			// Don't write an unstripped file when stripping was requested.
			res.Err = fmt.Errorf("stripping metadata: %w", err)
			return res
		}
		plaintext = stripped
		id, err := randomUUID()
		if err != nil {
			res.Err = err
			return res
		}
		name = id + ".jpg"
	default:
		base := strings.TrimSuffix(filepath.Base(src), filepath.Ext(src))
		name = base + ".bin"
		if jpegmeta.IsJPEG(plaintext) {
			name = base + ".jpg"
			if t, ok := jpegmeta.CaptureTime(plaintext); ok {
				name = t.Format("20060102-150405") + "_" + name
			}
		}
	}

	res.Output = filepath.Join(opts.OutDir, name)
	res.Status, res.Err = writeNew(res.Output, plaintext)
	return res
}

func decryptFile(path string, identity age.Identity) ([]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	r, err := age.Decrypt(io.LimitReader(f, MaxCiphertextSize+1), identity)
	if err != nil {
		var noMatch *age.NoIdentityMatchError
		if errors.As(err, &noMatch) {
			return nil, errors.New("not encrypted to this identity")
		}
		return nil, err
	}
	// The whole payload is read and authenticated before anything is written,
	// so a corrupt or truncated file never produces partial output.
	plaintext, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	if len(plaintext) > MaxCiphertextSize {
		return nil, errors.New("file too large")
	}
	return plaintext, nil
}

// countingIdentity records how many recipient stanzas a file's header has.
// age passes every stanza to Unwrap, and checks the header MAC (which covers
// all stanzas) only after a successful unwrap, so the count of a file that
// decrypts is authenticated. age file headers never contain padding or
// "grease" stanzas, so each stanza is a key the file can be decrypted with.
type countingIdentity struct {
	age.Identity
	stanzas int
}

func (c *countingIdentity) Unwrap(stanzas []*age.Stanza) ([]byte, error) {
	c.stanzas = len(stanzas)
	return c.Identity.Unwrap(stanzas)
}

// randomUUID returns a random (version 4) UUID string.
func randomUUID() (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16]), nil
}

// writeNew writes data to path only if path does not exist. If it exists with
// identical content, the write is reported as Skipped.
func writeNew(path string, data []byte) (Status, error) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if errors.Is(err, os.ErrExist) {
		existing, readErr := os.ReadFile(path)
		if readErr == nil && bytes.Equal(existing, data) {
			return Skipped, nil
		}
		return Failed, fmt.Errorf("%s already exists with different content", path)
	} else if err != nil {
		return Failed, err
	}
	if _, err := f.Write(data); err != nil {
		f.Close()
		os.Remove(path)
		return Failed, err
	}
	if err := f.Close(); err != nil {
		os.Remove(path)
		return Failed, err
	}
	return Written, nil
}
