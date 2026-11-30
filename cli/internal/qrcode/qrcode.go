// Package qrcode renders QR codes for the terminal and as PNG images.
package qrcode

import (
	"os"
	"strings"

	"rsc.io/qr"
)

const quietZone = 2 // modules of light border around the code

// Terminal renders text as a QR code using half-block characters, two
// modules per character cell. Colors are set explicitly (black on white) so
// the code scans correctly on both light and dark terminal themes.
func Terminal(text string) (string, error) {
	code, err := qr.Encode(text, qr.M)
	if err != nil {
		return "", err
	}
	black := func(x, y int) bool {
		x -= quietZone
		y -= quietZone
		return x >= 0 && y >= 0 && x < code.Size && y < code.Size && code.Black(x, y)
	}

	const (
		fgBlack = "\x1b[30m"
		fgWhite = "\x1b[97m"
		bgBlack = "\x1b[40m"
		bgWhite = "\x1b[107m"
		reset   = "\x1b[0m"
	)
	size := code.Size + 2*quietZone
	var b strings.Builder
	for y := 0; y < size; y += 2 {
		for x := 0; x < size; x++ {
			// Upper half block: foreground = top module, background = bottom module.
			if black(x, y) {
				b.WriteString(fgBlack)
			} else {
				b.WriteString(fgWhite)
			}
			if black(x, y+1) {
				b.WriteString(bgBlack)
			} else {
				b.WriteString(bgWhite)
			}
			b.WriteString("▀")
		}
		b.WriteString(reset + "\n")
	}
	return b.String(), nil
}

// WritePNG writes text as a QR code PNG to path. It refuses to overwrite an
// existing file.
func WritePNG(text, path string) error {
	code, err := qr.Encode(text, qr.M)
	if err != nil {
		return err
	}
	code.Scale = 8
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return err
	}
	if _, err := f.Write(code.PNG()); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}
