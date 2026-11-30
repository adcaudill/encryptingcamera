package decrypt

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/jpeg"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"filippo.io/age"
)

type fixture struct {
	id     *age.X25519Identity
	in     string
	out    string
	photos map[string][]byte // source base name -> plaintext
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	id, err := age.GenerateX25519Identity()
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	return &fixture{
		id:     id,
		in:     filepath.Join(dir, "in"),
		out:    filepath.Join(dir, "out"),
		photos: map[string][]byte{},
	}
}

func (f *fixture) add(t *testing.T, name string, plaintext []byte, to age.Recipient) {
	t.Helper()
	if err := os.MkdirAll(f.in, 0o700); err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	w, err := age.Encrypt(&buf, to)
	if err != nil {
		t.Fatal(err)
	}
	w.Write(plaintext)
	w.Close()
	if err := os.WriteFile(filepath.Join(f.in, name+".age"), buf.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	f.photos[name] = plaintext
}

func testJPEG(t *testing.T, dateTimeOriginal string) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, image.NewGray(image.Rect(0, 0, 8, 8)), nil); err != nil {
		t.Fatal(err)
	}
	jpg := buf.Bytes()
	if dateTimeOriginal == "" {
		return jpg
	}
	// Minimal EXIF: IFD0 -> Exif IFD -> DateTimeOriginal, plus a GPS marker string.
	le := binary.LittleEndian
	dto := append([]byte(dateTimeOriginal), 0)
	tiff := []byte{'I', 'I', 42, 0, 8, 0, 0, 0}
	entry := func(tag, typ uint16, count, val uint32) []byte {
		e := make([]byte, 12)
		le.PutUint16(e, tag)
		le.PutUint16(e[2:], typ)
		le.PutUint32(e[4:], count)
		le.PutUint32(e[8:], val)
		return e
	}
	tiff = append(tiff, 1, 0)
	tiff = append(tiff, entry(0x8769, 4, 1, 26)...) // Exif IFD at 8+2+12+4 = 26
	tiff = append(tiff, 0, 0, 0, 0)
	tiff = append(tiff, 1, 0)
	tiff = append(tiff, entry(0x9003, 2, uint32(len(dto)), 44)...) // data at 26+2+12+4 = 44
	tiff = append(tiff, 0, 0, 0, 0)
	tiff = append(tiff, dto...)
	tiff = append(tiff, []byte("GPS-SECRET")...)
	payload := append([]byte("Exif\x00\x00"), tiff...)
	seg := []byte{0xFF, 0xE1, 0, 0}
	binary.BigEndian.PutUint16(seg[2:], uint16(len(payload)+2))
	seg = append(seg, payload...)
	return append(append([]byte{0xFF, 0xD8}, seg...), jpg[2:]...)
}

func readOut(t *testing.T, dir string) map[string][]byte {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	m := map[string][]byte{}
	for _, e := range entries {
		b, _ := os.ReadFile(filepath.Join(dir, e.Name()))
		m[e.Name()] = b
	}
	return m
}

func TestDecryptNamesAndContent(t *testing.T) {
	f := newFixture(t)
	withTime := testJPEG(t, "2026:11:29 21:34:12")
	noTime := testJPEG(t, "")
	f.add(t, "aaaa", withTime, f.id.Recipient())
	f.add(t, "bbbb", noTime, f.id.Recipient())
	f.add(t, "cccc", []byte("not an image"), f.id.Recipient())
	os.WriteFile(filepath.Join(f.in, "notes.txt"), []byte("ignored"), 0o600)

	results, err := Run(Options{InDir: f.in, OutDir: f.out}, f.id)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range results {
		if r.Status != Written {
			t.Errorf("%s: status %v, err %v", r.Source, r.Status, r.Err)
		}
	}

	got := readOut(t, f.out)
	want := map[string][]byte{
		"20261129-213412_aaaa.jpg": withTime,
		"bbbb.jpg":                 noTime,
		"cccc.bin":                 []byte("not an image"),
	}
	if len(got) != len(want) {
		t.Fatalf("output files = %v", keys(got))
	}
	for name, data := range want {
		if !bytes.Equal(got[name], data) {
			t.Errorf("%s: content mismatch or missing", name)
		}
	}
}

func TestRerunSkipsAndNeverOverwrites(t *testing.T) {
	f := newFixture(t)
	f.add(t, "aaaa", testJPEG(t, ""), f.id.Recipient())
	if _, err := Run(Options{InDir: f.in, OutDir: f.out}, f.id); err != nil {
		t.Fatal(err)
	}

	results, _ := Run(Options{InDir: f.in, OutDir: f.out}, f.id)
	if results[0].Status != Skipped {
		t.Errorf("re-run status = %v, want Skipped", results[0].Status)
	}

	// A different file already at the output path must not be overwritten.
	outPath := filepath.Join(f.out, "aaaa.jpg")
	os.WriteFile(outPath, []byte("user's edited copy"), 0o600)
	results, _ = Run(Options{InDir: f.in, OutDir: f.out}, f.id)
	if results[0].Status != Failed {
		t.Errorf("conflict status = %v, want Failed", results[0].Status)
	}
	if b, _ := os.ReadFile(outPath); string(b) != "user's edited copy" {
		t.Error("existing file was overwritten")
	}
}

func TestFailuresDoNotStopOthers(t *testing.T) {
	f := newFixture(t)
	other, _ := age.GenerateX25519Identity()
	f.add(t, "good", testJPEG(t, ""), f.id.Recipient())
	f.add(t, "wrongkey", testJPEG(t, ""), other.Recipient())
	f.add(t, "corrupt", testJPEG(t, ""), f.id.Recipient())

	// Flip a byte in the last chunk: authentication fails at the end of the
	// stream, after earlier data was readable.
	p := filepath.Join(f.in, "corrupt.age")
	b, _ := os.ReadFile(p)
	b[len(b)-5] ^= 0xFF
	os.WriteFile(p, b, 0o600)

	results, err := Run(Options{InDir: f.in, OutDir: f.out}, f.id)
	if err != nil {
		t.Fatal(err)
	}
	status := map[string]Status{}
	for _, r := range results {
		status[strings.TrimSuffix(filepath.Base(r.Source), ".age")] = r.Status
	}
	if status["good"] != Written || status["wrongkey"] != Failed || status["corrupt"] != Failed {
		t.Fatalf("statuses = %v", status)
	}
	got := readOut(t, f.out)
	if len(got) != 1 || got["good.jpg"] == nil {
		t.Fatalf("output = %v; failed files must not leave partial output", keys(got))
	}
}

func TestStripMetadata(t *testing.T) {
	f := newFixture(t)
	f.add(t, "aaaa", testJPEG(t, "2026:11:29 21:34:12"), f.id.Recipient())
	f.add(t, "bbbb", []byte("not an image"), f.id.Recipient())

	results, err := Run(Options{InDir: f.in, OutDir: f.out, StripMetadata: true}, f.id)
	if err != nil {
		t.Fatal(err)
	}
	got := readOut(t, f.out)
	// The name still uses the capture time, read before stripping.
	jpg := got["20261129-213412_aaaa.jpg"]
	if jpg == nil {
		t.Fatalf("output = %v", keys(got))
	}
	if bytes.Contains(jpg, []byte("GPS-SECRET")) || bytes.Contains(jpg, []byte("2026:11:29")) {
		t.Error("metadata not stripped")
	}
	if _, err := jpeg.Decode(bytes.NewReader(jpg)); err != nil {
		t.Errorf("stripped output does not decode: %v", err)
	}
	for _, r := range results {
		if strings.Contains(r.Source, "bbbb") && r.Note == "" {
			t.Error("expected a note for non-JPEG content")
		}
	}
}

func keys(m map[string][]byte) []string {
	var k []string
	for name := range m {
		k = append(k, name)
	}
	return k
}
