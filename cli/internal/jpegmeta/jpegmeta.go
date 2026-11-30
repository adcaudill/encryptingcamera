// Package jpegmeta reads and strips JPEG metadata without re-encoding.
//
// Stripping removes everything that can identify a person, place, or device
// (EXIF including GPS and serial numbers, XMP, IPTC, comments, and any
// secondary images appended after the primary image, such as MPF gain maps
// or depth maps, which carry their own metadata). It keeps what's needed to
// display the image correctly: the JFIF header, the ICC color profile, the
// Adobe color transform marker, and the EXIF orientation, which is re-emitted
// as a minimal EXIF block containing only that tag.
package jpegmeta

import (
	"bytes"
	"encoding/binary"
	"errors"
	"time"
)

var (
	ErrNotJPEG   = errors.New("not a JPEG file")
	ErrTruncated = errors.New("truncated or malformed JPEG")
)

const (
	markerSOI  = 0xD8
	markerEOI  = 0xD9
	markerSOS  = 0xDA
	markerAPP0 = 0xE0
	markerAPP1 = 0xE1
	markerAPP2 = 0xE2
	markerAPPE = 0xEE
	markerCOM  = 0xFE
)

var exifHeader = []byte("Exif\x00\x00")

// IsJPEG reports whether data starts with a JPEG SOI marker.
func IsJPEG(data []byte) bool {
	return len(data) >= 3 && data[0] == 0xFF && data[1] == markerSOI && data[2] == 0xFF
}

type segment struct {
	marker  byte
	payload []byte // excludes the marker and length bytes
	raw     []byte // the complete segment, including marker and length
}

// scan walks the primary image. It calls fn for every segment before the
// first SOS, then returns the bytes from the first SOS through the primary
// image's EOI (inclusive). Data after that EOI is not returned.
func scan(data []byte, fn func(segment)) (imageData []byte, err error) {
	if !IsJPEG(data) {
		return nil, ErrNotJPEG
	}
	i := 2
	for {
		// Skip fill bytes (0xFF padding before a marker is allowed).
		for i < len(data) && data[i] == 0xFF && i+1 < len(data) && data[i+1] == 0xFF {
			i++
		}
		if i+2 > len(data) || data[i] != 0xFF {
			return nil, ErrTruncated
		}
		marker := data[i+1]
		if marker == markerEOI {
			return nil, ErrTruncated // EOI before any image data
		}
		if i+4 > len(data) {
			return nil, ErrTruncated
		}
		length := int(binary.BigEndian.Uint16(data[i+2:]))
		if length < 2 || i+2+length > len(data) {
			return nil, ErrTruncated
		}
		if marker == markerSOS {
			end, err := findEOI(data, i)
			if err != nil {
				return nil, err
			}
			return data[i:end], nil
		}
		fn(segment{
			marker:  marker,
			payload: data[i+4 : i+2+length],
			raw:     data[i : i+2+length],
		})
		i += 2 + length
	}
}

// findEOI returns the index just past the primary image's EOI marker,
// starting from the first SOS at start. Inside entropy-coded data a literal
// 0xFF is always followed by 0x00 (byte stuffing) or a restart marker, so the
// first other marker is structural: another table or scan segment for
// progressive JPEGs, or EOI.
func findEOI(data []byte, start int) (int, error) {
	i := start
	for i+1 < len(data) {
		if data[i] != 0xFF {
			i++
			continue
		}
		m := data[i+1]
		switch {
		case m == 0x00, m == 0xFF, m >= 0xD0 && m <= 0xD7:
			i += 2 - boolToInt(m == 0xFF) // 0xFF 0xFF: re-examine from the second 0xFF
		case m == markerEOI:
			return i + 2, nil
		default:
			// A segment with a length (SOS, DHT, DQT, DRI, ...): skip its header,
			// then keep scanning the entropy-coded data that follows.
			if i+4 > len(data) {
				return 0, ErrTruncated
			}
			length := int(binary.BigEndian.Uint16(data[i+2:]))
			if length < 2 || i+2+length > len(data) {
				return 0, ErrTruncated
			}
			i += 2 + length
		}
	}
	return 0, ErrTruncated
}

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// exifTIFF returns the TIFF payload of the first EXIF APP1 segment, if any.
func exifTIFF(data []byte) []byte {
	var tiff []byte
	_, _ = scan(data, func(s segment) {
		if tiff == nil && s.marker == markerAPP1 && bytes.HasPrefix(s.payload, exifHeader) {
			tiff = s.payload[len(exifHeader):]
		}
	})
	return tiff
}

// CaptureTime returns the EXIF DateTimeOriginal (falling back to DateTime)
// as a wall-clock time. The result has no meaningful time zone; it's the
// camera's local time, which is what users expect in a filename.
func CaptureTime(data []byte) (time.Time, bool) {
	t, ok := parseTIFF(exifTIFF(data))
	if !ok {
		return time.Time{}, false
	}
	for _, s := range []string{t.dateTimeOriginal, t.dateTime} {
		if s == "" {
			continue
		}
		if parsed, err := time.Parse("2006:01:02 15:04:05", s); err == nil {
			return parsed, true
		}
	}
	return time.Time{}, false
}

// Orientation returns the EXIF orientation (1-8), if present and valid.
func Orientation(data []byte) (uint16, bool) {
	t, ok := parseTIFF(exifTIFF(data))
	if !ok || t.orientation < 1 || t.orientation > 8 {
		return 0, false
	}
	return t.orientation, true
}

// Strip returns a copy of data with identifying metadata removed (see the
// package documentation). The image data itself is not modified.
func Strip(data []byte) ([]byte, error) {
	orientation, hasOrientation := Orientation(data)

	var kept [][]byte
	imageData, err := scan(data, func(s segment) {
		if keepSegment(s) {
			kept = append(kept, s.raw)
		}
	})
	if err != nil {
		return nil, err
	}

	out := make([]byte, 0, len(data))
	out = append(out, 0xFF, markerSOI)
	inserted := !hasOrientation || orientation == 1
	for _, raw := range kept {
		out = append(out, raw...)
		// Put the orientation block right after JFIF (APP0), if there is one.
		if !inserted && raw[1] == markerAPP0 {
			out = append(out, orientationSegment(orientation)...)
			inserted = true
		}
	}
	if !inserted {
		out = append(out[:2], append(orientationSegment(orientation), out[2:]...)...)
	}
	out = append(out, imageData...)
	return out, nil
}

func keepSegment(s segment) bool {
	switch {
	case s.marker == markerAPP0:
		return bytes.HasPrefix(s.payload, []byte("JFIF\x00"))
	case s.marker == markerAPP2:
		return bytes.HasPrefix(s.payload, []byte("ICC_PROFILE\x00"))
	case s.marker == markerAPPE:
		return bytes.HasPrefix(s.payload, []byte("Adobe"))
	case s.marker >= markerAPP0 && s.marker <= 0xEF:
		return false // EXIF, XMP, MPF, IPTC/Photoshop, vendor data
	case s.marker == markerCOM:
		return false
	default:
		return true // DQT, SOF, DHT, DRI, ...: needed to decode the image
	}
}

// orientationSegment builds an APP1 EXIF segment containing only the
// orientation tag.
func orientationSegment(orientation uint16) []byte {
	tiff := []byte{
		'M', 'M', 0x00, 0x2A, // big-endian TIFF
		0x00, 0x00, 0x00, 0x08, // IFD0 at offset 8
		0x00, 0x01, // one entry
		0x01, 0x12, // tag: Orientation
		0x00, 0x03, // type: SHORT
		0x00, 0x00, 0x00, 0x01, // count: 1
		byte(orientation >> 8), byte(orientation), 0x00, 0x00, // value, padded
		0x00, 0x00, 0x00, 0x00, // no next IFD
	}
	payload := append(append([]byte{}, exifHeader...), tiff...)
	seg := []byte{0xFF, markerAPP1, 0, 0}
	binary.BigEndian.PutUint16(seg[2:], uint16(len(payload)+2))
	return append(seg, payload...)
}
