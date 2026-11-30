package qrcode

import (
	"strings"
	"testing"

	"rsc.io/qr"
)

const recipient = "age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn"

// TestTerminalMatchesCode reconstructs the module grid from the rendered
// half-block output and compares it with the encoder's grid.
func TestTerminalMatchesCode(t *testing.T) {
	out, err := Terminal(recipient)
	if err != nil {
		t.Fatal(err)
	}
	code, _ := qr.Encode(recipient, qr.M)
	size := code.Size + 2*quietZone

	lines := strings.Split(strings.TrimSuffix(out, "\n"), "\n")
	if want := (size + 1) / 2; len(lines) != want {
		t.Fatalf("got %d lines, want %d", len(lines), want)
	}

	grid := make([][]bool, len(lines)*2)
	for i := range grid {
		grid[i] = make([]bool, size)
	}
	for row, line := range lines {
		cells := strings.Split(strings.TrimSuffix(line, "\x1b[0m"), "▀")
		cells = cells[:len(cells)-1] // trailing empty element after the last block
		if len(cells) != size {
			t.Fatalf("line %d has %d cells, want %d", row, len(cells), size)
		}
		for x, cell := range cells {
			grid[row*2][x] = strings.Contains(cell, "\x1b[30m")   // black foreground: top module
			grid[row*2+1][x] = strings.Contains(cell, "\x1b[40m") // black background: bottom module
		}
	}

	for y := 0; y < size; y++ {
		for x := 0; x < size; x++ {
			cx, cy := x-quietZone, y-quietZone
			want := cx >= 0 && cy >= 0 && cx < code.Size && cy < code.Size && code.Black(cx, cy)
			if grid[y][x] != want {
				t.Fatalf("module (%d,%d) = %v, want %v", x, y, grid[y][x], want)
			}
		}
	}
}
