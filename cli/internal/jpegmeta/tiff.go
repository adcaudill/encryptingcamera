package jpegmeta

import (
	"encoding/binary"
	"strings"
)

const (
	tagOrientation      = 0x0112
	tagDateTime         = 0x0132
	tagExifIFD          = 0x8769
	tagDateTimeOriginal = 0x9003

	typeASCII = 2
	typeShort = 3
	typeLong  = 4
)

type tiffInfo struct {
	orientation      uint16
	dateTime         string
	dateTimeOriginal string
}

// parseTIFF extracts the few tags we use from an EXIF TIFF block. Every read
// is bounds-checked; malformed input yields ok=false or empty fields, never a
// panic.
func parseTIFF(b []byte) (info tiffInfo, ok bool) {
	if len(b) < 8 {
		return info, false
	}
	var bo binary.ByteOrder
	switch string(b[:2]) {
	case "II":
		bo = binary.LittleEndian
	case "MM":
		bo = binary.BigEndian
	default:
		return info, false
	}
	if bo.Uint16(b[2:]) != 42 {
		return info, false
	}

	exifOffset := uint32(0)
	readIFD(b, bo, bo.Uint32(b[4:]), func(tag, typ uint16, count uint32, value []byte) {
		switch {
		case tag == tagOrientation && typ == typeShort && count >= 1:
			info.orientation = bo.Uint16(value)
		case tag == tagDateTime && typ == typeASCII:
			info.dateTime = readASCII(b, bo, count, value)
		case tag == tagExifIFD && typ == typeLong && count == 1:
			exifOffset = bo.Uint32(value)
		}
	})
	if exifOffset != 0 {
		readIFD(b, bo, exifOffset, func(tag, typ uint16, count uint32, value []byte) {
			if tag == tagDateTimeOriginal && typ == typeASCII {
				info.dateTimeOriginal = readASCII(b, bo, count, value)
			}
		})
	}
	return info, true
}

// readIFD calls fn for each entry of the IFD at offset. value is the 4-byte
// value/offset field.
func readIFD(b []byte, bo binary.ByteOrder, offset uint32, fn func(tag, typ uint16, count uint32, value []byte)) {
	if uint64(offset)+2 > uint64(len(b)) {
		return
	}
	n := int(bo.Uint16(b[offset:]))
	start := int(offset) + 2
	for i := 0; i < n; i++ {
		e := start + i*12
		if e+12 > len(b) {
			return
		}
		fn(bo.Uint16(b[e:]), bo.Uint16(b[e+2:]), bo.Uint32(b[e+4:]), b[e+8:e+12])
	}
}

// readASCII returns an ASCII tag's value (inline if <= 4 bytes, else at the
// offset in value), without the trailing NUL.
func readASCII(b []byte, bo binary.ByteOrder, count uint32, value []byte) string {
	var raw []byte
	if count <= 4 {
		raw = value[:count]
	} else {
		off := uint64(bo.Uint32(value))
		if off+uint64(count) > uint64(len(b)) {
			return ""
		}
		raw = b[off : off+uint64(count)]
	}
	return strings.TrimRight(string(raw), "\x00 ")
}
