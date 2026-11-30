package jpegmeta

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/jpeg"
	"testing"
	"time"
)

// baseJPEG returns a small, valid JPEG (SOI + JFIF APP0 + tables + scan + EOI).
func baseJPEG(t testing.TB) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for i := range img.Pix {
		img.Pix[i] = byte(i * 7)
	}
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, nil); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func appSegment(marker byte, payload []byte) []byte {
	seg := []byte{0xFF, marker, 0, 0}
	binary.BigEndian.PutUint16(seg[2:], uint16(len(payload)+2))
	return append(seg, payload...)
}

// exifPayload builds an EXIF APP1 payload (little-endian TIFF) with IFD0
// {Orientation, Make, GPS IFD pointer} -> Exif IFD {DateTimeOriginal}, and
// a GPS IFD containing a recognizable latitude marker string.
func exifPayload(orientation uint16, dateTimeOriginal string) []byte {
	le := binary.LittleEndian
	tiff := make([]byte, 0, 256)
	tiff = append(tiff, 'I', 'I', 42, 0, 8, 0, 0, 0)

	const ifd0Off = 8
	const ifd0Entries = 4
	exifIFDOff := ifd0Off + 2 + ifd0Entries*12 + 4
	exifEntries := 1
	gpsIFDOff := exifIFDOff + 2 + exifEntries*12 + 4
	gpsEntries := 1
	dataOff := gpsIFDOff + 2 + gpsEntries*12 + 4

	makeStr := []byte("SECRET-DEVICE-SERIAL\x00")
	dto := append([]byte(dateTimeOriginal), 0)
	gpsStr := []byte("GPS-LATITUDE-48.8584\x00")
	makeOff := dataOff
	dtoOff := makeOff + len(makeStr)
	gpsStrOff := dtoOff + len(dto)

	entry := func(tag, typ uint16, count, value uint32) []byte {
		e := make([]byte, 12)
		le.PutUint16(e[0:], tag)
		le.PutUint16(e[2:], typ)
		le.PutUint32(e[4:], count)
		le.PutUint32(e[8:], value)
		return e
	}
	u16 := func(v int) []byte { b := make([]byte, 2); le.PutUint16(b, uint16(v)); return b }
	u32 := func(v int) []byte { b := make([]byte, 4); le.PutUint32(b, uint32(v)); return b }

	tiff = append(tiff, u16(ifd0Entries)...)
	tiff = append(tiff, entry(0x010F, typeASCII, uint32(len(makeStr)), uint32(makeOff))...) // Make
	tiff = append(tiff, entry(tagOrientation, typeShort, 1, uint32(orientation))...)
	tiff = append(tiff, entry(tagExifIFD, typeLong, 1, uint32(exifIFDOff))...)
	tiff = append(tiff, entry(0x8825, typeLong, 1, uint32(gpsIFDOff))...) // GPS IFD
	tiff = append(tiff, u32(0)...)

	tiff = append(tiff, u16(exifEntries)...)
	tiff = append(tiff, entry(tagDateTimeOriginal, typeASCII, uint32(len(dto)), uint32(dtoOff))...)
	tiff = append(tiff, u32(0)...)

	tiff = append(tiff, u16(gpsEntries)...)
	tiff = append(tiff, entry(0x0002, typeASCII, uint32(len(gpsStr)), uint32(gpsStrOff))...)
	tiff = append(tiff, u32(0)...)

	tiff = append(tiff, makeStr...)
	tiff = append(tiff, dto...)
	tiff = append(tiff, gpsStr...)
	return append([]byte("Exif\x00\x00"), tiff...)
}

// iphoneLikeJPEG inserts, after SOI: EXIF, XMP, MPF, ICC, a comment, and
// appends a secondary image (with its own EXIF) after EOI, as MPF files do.
func iphoneLikeJPEG(t testing.TB, orientation uint16) []byte {
	t.Helper()
	base := baseJPEG(t)
	secondary := baseJPEG(t)
	secondary = insertAfterSOI(secondary, appSegment(markerAPP1, exifPayload(1, "2020:01:01 00:00:00")))

	segs := bytes.Join([][]byte{
		// Go's encoder writes no JFIF header; add one so its preservation is tested.
		appSegment(markerAPP0, []byte("JFIF\x00\x01\x01\x00\x00\x48\x00\x48\x00\x00")),
		appSegment(markerAPP1, exifPayload(orientation, "2026:11:29 21:34:12")),
		appSegment(markerAPP1, []byte("http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta>XMP-SECRET</x:xmpmeta>")),
		appSegment(markerAPP2, []byte("MPF\x00MPF-SECRET")),
		appSegment(markerAPP2, []byte("ICC_PROFILE\x00\x01\x01fake-icc-data")),
		appSegment(0xED, []byte("Photoshop 3.0\x00IPTC-SECRET")),
		appSegment(markerCOM, []byte("COMMENT-SECRET")),
	}, nil)
	return append(insertAfterSOI(base, segs), secondary...)
}

func insertAfterSOI(jpg, segs []byte) []byte {
	out := append([]byte{}, jpg[:2]...)
	out = append(out, segs...)
	return append(out, jpg[2:]...)
}

func TestCaptureTimeAndOrientation(t *testing.T) {
	data := iphoneLikeJPEG(t, 6)
	ts, ok := CaptureTime(data)
	if !ok {
		t.Fatal("no capture time")
	}
	if want := time.Date(2026, 11, 29, 21, 34, 12, 0, time.UTC); !ts.Equal(want) {
		t.Errorf("capture time = %v, want %v", ts, want)
	}
	if o, ok := Orientation(data); !ok || o != 6 {
		t.Errorf("orientation = %d, %v; want 6", o, ok)
	}
}

func TestNoMetadata(t *testing.T) {
	data := baseJPEG(t)
	if _, ok := CaptureTime(data); ok {
		t.Error("unexpected capture time")
	}
	if _, ok := Orientation(data); ok {
		t.Error("unexpected orientation")
	}
	stripped, err := Strip(data)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(stripped, data) {
		t.Error("stripping a metadata-free JPEG changed it")
	}
}

func TestStripRemovesIdentifyingData(t *testing.T) {
	data := iphoneLikeJPEG(t, 6)
	stripped, err := Strip(data)
	if err != nil {
		t.Fatal(err)
	}

	for _, secret := range []string{
		"SECRET-DEVICE-SERIAL", "GPS-LATITUDE", "XMP-SECRET", "MPF-SECRET",
		"IPTC-SECRET", "COMMENT-SECRET", "2026:11:29", "2020:01:01",
	} {
		if bytes.Contains(stripped, []byte(secret)) {
			t.Errorf("stripped output still contains %q", secret)
		}
	}
	if !bytes.Contains(stripped, []byte("ICC_PROFILE")) {
		t.Error("ICC profile was removed")
	}
	if !bytes.Contains(stripped, []byte("JFIF")) {
		t.Error("JFIF header was removed")
	}
	if o, ok := Orientation(stripped); !ok || o != 6 {
		t.Errorf("orientation after strip = %d, %v; want 6", o, ok)
	}
	if !bytes.HasSuffix(stripped, []byte{0xFF, markerEOI}) {
		t.Error("output does not end at the primary image's EOI")
	}

	img, err := jpeg.Decode(bytes.NewReader(stripped))
	if err != nil {
		t.Fatalf("stripped JPEG does not decode: %v", err)
	}
	orig, _ := jpeg.Decode(bytes.NewReader(data))
	if !sameImage(img, orig) {
		t.Error("image data changed")
	}

	again, err := Strip(stripped)
	if err != nil || !bytes.Equal(again, stripped) {
		t.Error("Strip is not idempotent")
	}
}

func TestStripOrientationOneOmitsEXIF(t *testing.T) {
	stripped, err := Strip(iphoneLikeJPEG(t, 1))
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(stripped, []byte("Exif\x00\x00")) {
		t.Error("orientation 1 is the default; no EXIF block should be written")
	}
}

func TestStripWithoutJFIF(t *testing.T) {
	// AVFoundation JPEGs typically have no APP0; orientation must still be kept.
	base := baseJPEG(t)
	var noJFIF []byte
	_, err := scan(base, func(s segment) {
		if s.marker != markerAPP0 {
			noJFIF = append(noJFIF, s.raw...)
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	img, _ := scan(base, func(segment) {})
	data := append([]byte{0xFF, markerSOI}, appSegment(markerAPP1, exifPayload(8, "2026:01:02 03:04:05"))...)
	data = append(data, noJFIF...)
	data = append(data, img...)

	stripped, err := Strip(data)
	if err != nil {
		t.Fatal(err)
	}
	if o, ok := Orientation(stripped); !ok || o != 8 {
		t.Errorf("orientation = %d, %v; want 8", o, ok)
	}
	if _, err := jpeg.Decode(bytes.NewReader(stripped)); err != nil {
		t.Fatalf("does not decode: %v", err)
	}
}

func TestProgressiveScansAreKept(t *testing.T) {
	// Simulate multiple scans: insert a second DHT segment and SOS mid-stream.
	// The real check is that findEOI walks past segment headers that occur
	// after the first SOS rather than stopping at them.
	base := baseJPEG(t)
	img, err := scan(base, func(segment) {})
	if err != nil {
		t.Fatal(err)
	}
	eoi := len(img) - 2
	extra := appSegment(0xC4, []byte{0x00}) // DHT-like header
	multi := append(append(append([]byte{}, img[:eoi]...), extra...), img[eoi:]...)
	data := append(append([]byte{}, base[:len(base)-len(img)]...), multi...)
	data = append(data, []byte("TRAILING-SECONDARY")...)

	stripped, err := Strip(data)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(stripped, extra) {
		t.Error("segment inside scan data was dropped")
	}
	if bytes.Contains(stripped, []byte("TRAILING-SECONDARY")) {
		t.Error("trailing data kept")
	}
}

func TestRejectsNonJPEG(t *testing.T) {
	for _, data := range [][]byte{nil, []byte("hello"), {0xFF, 0xD8}, {0xFF, 0xD8, 0xFF, 0xE1, 0x00}} {
		if _, err := Strip(data); err == nil {
			t.Errorf("Strip(%x) succeeded", data)
		}
	}
}

func FuzzStrip(f *testing.F) {
	f.Add(baseJPEG(f))
	f.Add(iphoneLikeJPEG(f, 6))
	f.Fuzz(func(t *testing.T, data []byte) {
		CaptureTime(data)
		Orientation(data)
		out, err := Strip(data)
		if err == nil && !IsJPEG(out) {
			t.Fatal("Strip produced non-JPEG output")
		}
	})
}

func FuzzParseTIFF(f *testing.F) {
	f.Add(exifPayload(6, "2026:11:29 21:34:12")[6:])
	f.Fuzz(func(t *testing.T, data []byte) {
		parseTIFF(data)
	})
}

func sameImage(a, b image.Image) bool {
	if a.Bounds() != b.Bounds() {
		return false
	}
	for y := a.Bounds().Min.Y; y < a.Bounds().Max.Y; y++ {
		for x := a.Bounds().Min.X; x < a.Bounds().Max.X; x++ {
			if color.RGBAModel.Convert(a.At(x, y)) != color.RGBAModel.Convert(b.At(x, y)) {
				return false
			}
		}
	}
	return true
}
