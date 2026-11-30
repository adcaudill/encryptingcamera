package main

// Differential fuzzing of the Swift recipient parser (AgeRecipient.init)
// against the reference Go implementation.
//
// Inputs are generated from valid recipients by mutation. Most mutations
// re-encode with a valid bech32 checksum, because random edits almost never
// produce one and would only exercise the checksum rejection path.
//
// Expected Swift behavior, derived from the reference:
//   - Only surrounding ASCII whitespace is trimmed. Any non-ASCII character,
//     including invisible ones like U+200B at either end, causes rejection.
//   - All-uppercase input is accepted and canonicalized to lowercase. The
//     reference only accepts lowercase, so it is consulted on the lowercased
//     string. Mixed case is rejected.
//   - Low-order X25519 points are rejected at parse time. The reference
//     accepts them and fails only when wrapping, so they're checked separately.
//   - An accepted recipient's canonical form equals the reference's String().

import (
	"bufio"
	"bytes"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	mrand "math/rand/v2"
	"os"
	"os/exec"
	"strings"

	"filippo.io/age"
	"golang.org/x/crypto/curve25519"
)

const bech32Charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

func bech32Polymod(values []byte) uint32 {
	gen := []uint32{0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3}
	chk := uint32(1)
	for _, v := range values {
		top := chk >> 25
		chk = (chk&0x1ffffff)<<5 ^ uint32(v)
		for i := 0; i < 5; i++ {
			if (top>>i)&1 == 1 {
				chk ^= gen[i]
			}
		}
	}
	return chk
}

func bech32HRPExpand(hrp string) []byte {
	h := []byte(strings.ToLower(hrp))
	out := make([]byte, 0, 2*len(h)+1)
	for _, c := range h {
		out = append(out, c>>5)
	}
	out = append(out, 0)
	for _, c := range h {
		out = append(out, c&31)
	}
	return out
}

// bech32Encode5 encodes 5-bit values with a valid checksum. hrp is used
// verbatim, so it may contain any characters (including invalid ones).
func bech32Encode5(hrp string, values []byte) string {
	poly := bech32Polymod(append(append(bech32HRPExpand(hrp), values...), 0, 0, 0, 0, 0, 0)) ^ 1
	var b strings.Builder
	b.WriteString(hrp)
	b.WriteByte('1')
	for _, v := range values {
		b.WriteByte(bech32Charset[v&31])
	}
	for i := 0; i < 6; i++ {
		b.WriteByte(bech32Charset[(poly>>(5*(5-i)))&31])
	}
	return b.String()
}

func to5Bits(data []byte) []byte {
	var out []byte
	acc, bits := uint32(0), 0
	for _, b := range data {
		acc = acc<<8 | uint32(b)
		bits += 8
		for bits >= 5 {
			bits -= 5
			out = append(out, byte(acc>>bits)&31)
		}
	}
	if bits > 0 {
		out = append(out, byte(acc<<(5-bits))&31)
	}
	return out
}

func bech32Encode(hrp string, data []byte) string { return bech32Encode5(hrp, to5Bits(data)) }

// Low-order points on Curve25519 (u-coordinates, little-endian), plus
// non-canonical encodings of them.
var lowOrderPoints = func() [][]byte {
	hexes := []string{
		"0000000000000000000000000000000000000000000000000000000000000000",
		"0100000000000000000000000000000000000000000000000000000000000000",
		"e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800",
		"5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157",
		"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
		"eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
	}
	var out [][]byte
	for _, h := range hexes {
		b, _ := hex.DecodeString(h)
		out = append(out, b)
	}
	return out
}()

type parseGen struct {
	r     *mrand.Rand
	valid []string
}

var (
	hrpChoices = []string{"age", "AGE", "agE", "ag", "agex", "age1pq", "age1", "a", "x", "age-secret-key-", "AGE-SECRET-KEY-", "ag e", "age\x7f", ""}
	wsChoices  = []string{" ", "\t", "\n", "\r", "\r\n", "\v", "\f", "  \n"}
	// Non-ASCII runes, including invisible and Unicode-whitespace characters.
	// Recipients are pure ASCII, so all of these must cause rejection, even at
	// the ends of an otherwise valid recipient.
	unicodeChoices = []string{"\u00e9", "\uff10", "\ufffd", "\U0001f600", "\u0131", "\u212a",
		"\u200b", "\ufeff", "\u00a0", "\u2028", "\u2029", "\u3000", "\u0085", "\u180e", "\u2060"}
)

func (g *parseGen) pick(s []string) string { return s[g.r.IntN(len(s))] }

func (g *parseGen) randBytes(n int) []byte {
	b := make([]byte, n)
	for i := range b {
		b[i] = byte(g.r.UintN(256))
	}
	return b
}

func (g *parseGen) randChar() string {
	switch g.r.IntN(4) {
	case 0:
		return string(bech32Charset[g.r.IntN(32)])
	case 1:
		return string(rune(33 + g.r.IntN(94))) // printable ASCII
	case 2:
		return string(rune(g.r.IntN(128))) // any ASCII, including controls
	default:
		return g.pick(unicodeChoices)
	}
}

// mutate applies one small edit to s.
func (g *parseGen) mutate(s string) string {
	runes := []rune(s)
	if len(runes) == 0 {
		return g.randChar()
	}
	i := g.r.IntN(len(runes))
	switch g.r.IntN(8) {
	case 0: // substitute
		return string(runes[:i]) + g.randChar() + string(runes[i+1:])
	case 1: // delete
		return string(runes[:i]) + string(runes[i+1:])
	case 2: // insert
		return string(runes[:i]) + g.randChar() + string(runes[i:])
	case 3: // flip case of one ASCII letter
		r := runes[i]
		if r >= 'a' && r <= 'z' {
			runes[i] = r - 32
		} else if r >= 'A' && r <= 'Z' {
			runes[i] = r + 32
		}
		return string(runes)
	case 4: // truncate
		return string(runes[:i])
	case 5: // swap adjacent
		if i+1 < len(runes) {
			runes[i], runes[i+1] = runes[i+1], runes[i]
		}
		return string(runes)
	case 6: // duplicate a span
		j := i + g.r.IntN(len(runes)-i)
		return string(runes[:j]) + string(runes[i:j]) + string(runes[j:])
	default: // uppercase everything
		return strings.ToUpper(s)
	}
}

func (g *parseGen) next() string {
	base := g.pick(g.valid)
	switch g.r.IntN(14) {
	case 0: // valid as-is
		return base
	case 1: // valid, uppercase
		return strings.ToUpper(base)
	case 2, 3: // 1-3 raw mutations (checksum almost always breaks)
		s := base
		for n := 1 + g.r.IntN(3); n > 0; n-- {
			s = g.mutate(s)
		}
		return s
	case 4: // valid checksum, random HRP, random length
		return bech32Encode(g.pick(hrpChoices), g.randBytes(g.r.IntN(70)))
	case 5: // valid checksum, "age", 32 random bytes (a valid point, mostly)
		return bech32Encode("age", g.randBytes(32))
	case 6: // valid checksum, "age", length near 32
		return bech32Encode("age", g.randBytes(28+g.r.IntN(9)))
	case 7: // low-order points
		s := bech32Encode("age", lowOrderPoints[g.r.IntN(len(lowOrderPoints))])
		if g.r.IntN(2) == 0 {
			s = strings.ToUpper(s)
		}
		return s
	case 8: // valid checksum, arbitrary 5-bit values (bad padding, odd lengths)
		vals := make([]byte, g.r.IntN(70))
		for i := range vals {
			vals[i] = byte(g.r.IntN(32))
		}
		return bech32Encode5("age", vals)
	case 9: // valid checksum over a mutated HRP or payload, then re-encoded
		hrp := g.mutate(g.pick(hrpChoices))
		return bech32Encode(hrp, g.randBytes(32))
	case 10: // whitespace around a valid (possibly uppercase) recipient
		s := base
		if g.r.IntN(2) == 0 {
			s = strings.ToUpper(s)
		}
		return g.pick(wsChoices) + s + g.pick(wsChoices)
	case 11: // whitespace inside, or non-ASCII (often invisible) characters at the ends
		if g.r.IntN(2) == 0 {
			i := g.r.IntN(len(base))
			return base[:i] + g.pick(wsChoices) + base[i:]
		}
		if g.r.IntN(2) == 0 {
			return g.pick(unicodeChoices) + base
		}
		return base + g.pick(unicodeChoices)
	case 12: // long inputs
		if g.r.IntN(2) == 0 {
			return bech32Encode("age", g.randBytes(200+g.r.IntN(3000)))
		}
		return strings.Repeat(base, 1+g.r.IntN(50))
	default: // random short strings
		var b strings.Builder
		for n := g.r.IntN(80); n > 0; n-- {
			b.WriteString(g.randChar())
		}
		return b.String()
	}
}

// expected returns the canonical recipient the Swift parser should produce,
// or ok=false if it should reject the input.
func expected(input string) (canonical string, ok bool) {
	s := strings.Trim(input, " \t\n\v\f\r")
	hasLower := strings.ContainsFunc(s, func(r rune) bool { return r >= 'a' && r <= 'z' })
	hasUpper := strings.ContainsFunc(s, func(r rune) bool { return r >= 'A' && r <= 'Z' })
	if hasLower && hasUpper {
		return "", false
	}
	// Recipients are pure ASCII. Reject anything else before lowercasing:
	// Unicode case mapping can turn non-ASCII runes into ASCII (U+212A KELVIN
	// SIGN lowercases to 'k'), which would make the model accept input that
	// neither the Swift parser nor age itself accepts.
	for i := 0; i < len(s); i++ {
		if s[i] >= 0x80 {
			return "", false
		}
	}
	lower := strings.Map(func(r rune) rune {
		if r >= 'A' && r <= 'Z' {
			return r + ('a' - 'A')
		}
		return r
	}, s)
	r, err := age.ParseX25519Recipient(lower)
	if err != nil {
		return "", false
	}
	if isLowOrder(r) {
		return "", false
	}
	return r.String(), true
}

func isLowOrder(r *age.X25519Recipient) bool {
	_, data, err := decodeRecipientBytes(r.String())
	if err != nil {
		return false
	}
	scalar := make([]byte, 32)
	rand.Read(scalar)
	_, err = curve25519.X25519(scalar, data)
	return err != nil // X25519 returns an error for an all-zero output
}

// decodeRecipientBytes extracts the 32-byte point from a canonical recipient.
func decodeRecipientBytes(s string) (string, []byte, error) {
	pos := strings.LastIndexByte(s, '1')
	if pos < 1 || len(s)-pos-1 < 6 {
		return "", nil, fmt.Errorf("bad recipient")
	}
	var vals []byte
	for _, c := range s[pos+1 : len(s)-6] {
		vals = append(vals, byte(strings.IndexRune(bech32Charset, c)))
	}
	var out []byte
	acc, bits := uint32(0), 0
	for _, v := range vals {
		acc = acc<<5 | uint32(v)
		bits += 5
		for bits >= 8 {
			bits -= 8
			out = append(out, byte(acc>>bits))
		}
	}
	return s[:pos], out, nil
}

// fuzzParse runs n generated inputs through the Swift parser and compares
// every result with the reference model. It returns the number of mismatches.
func fuzzParse(n int, seed uint64) int {
	g := &parseGen{r: mrand.New(mrand.NewPCG(seed, seed^0x9e3779b97f4a7c15))}
	// Valid recipients come from the seeded RNG so a seed reproduces every
	// input exactly. Random 32-byte strings are valid X25519 points except
	// for the handful of low-order ones, which the model handles anyway.
	for i := 0; i < 16; i++ {
		g.valid = append(g.valid, bech32Encode("age", g.randBytes(32)))
	}

	inputs := make([]string, n)
	var stdin bytes.Buffer
	for i := range inputs {
		s := strings.ToValidUTF8(g.next(), "�")
		inputs[i] = s
		stdin.WriteString(hex.EncodeToString([]byte(s)))
		stdin.WriteByte('\n')
	}

	cmd := exec.Command(*ageenc, "parse")
	cmd.Stdin = &stdin
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		fatalf("ageenc parse crashed or failed: %v (seed %d)", err, seed)
	}

	sc := bufio.NewScanner(bytes.NewReader(out))
	sc.Buffer(make([]byte, 1<<20), 1<<24)
	mismatches, accepted, i := 0, 0, 0
	for ; sc.Scan(); i++ {
		if i >= n {
			fatalf("ageenc parse produced more output lines than inputs")
		}
		line := sc.Text()
		got, gotOK := strings.CutPrefix(line, "ok ")
		want, wantOK := expected(inputs[i])
		if gotOK {
			accepted++
		}
		if gotOK != wantOK || (gotOK && got != want) {
			mismatches++
			if mismatches <= 20 {
				fmt.Fprintf(os.Stderr, "MISMATCH input=%q swift=%q expected ok=%v %q\n", inputs[i], line, wantOK, want)
			}
		}
	}
	if i != n {
		fatalf("ageenc parse produced %d lines for %d inputs (seed %d)", i, n, seed)
	}
	fmt.Printf("  parser differential: %d inputs, %d accepted, %d mismatches (seed %d)\n", n, accepted, mismatches, seed)
	return mismatches
}
