package main

import (
	"strings"
	"testing"
)

// Public test key from ios/AgeEncrypt/Tests/AgeEncryptTests/Fixtures.
const testRecipient = "age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn"

func TestParseRecipientAccepts(t *testing.T) {
	for _, in := range []string{
		testRecipient,
		strings.ToUpper(testRecipient),
		" \t" + testRecipient + "\r\n",
		"\v" + strings.ToUpper(testRecipient) + "\f",
	} {
		got, err := parseRecipient(in)
		if err != nil {
			t.Errorf("parseRecipient(%q): %v", in, err)
		} else if got != testRecipient {
			t.Errorf("parseRecipient(%q) = %q, want %q", in, got, testRecipient)
		}
	}
}

// Matches the iOS parser's rules (RecipientTests.rejectsNonASCIIWhitespace,
// rejectsUnicodeThatCaseMapsToASCII).
func TestParseRecipientRejects(t *testing.T) {
	cases := map[string]string{
		"kelvin sign":     strings.ReplaceAll(testRecipient, "k", "\u212a"),
		"kelvin upper":    strings.ToUpper(strings.ReplaceAll(testRecipient, "k", "\u212a")),
		"mixed case":      "age16KKNLX0U6J0ZVYYC9U3PM282GVAC29H5EMRG8AP3SSKN2N08GUUQ2YLTSN",
		"bad checksum":    testRecipient[:len(testRecipient)-1] + "q",
		"secret key":      "AGE-SECRET-KEY-1ZGSZY2YDPT7GJVVVS5MLKVQ9K8PKHJZULP67NL9E7ZWG6U0SUXCSP4Y980",
		"empty":           "",
		"whitespace only": " \n",
	}
	for _, ch := range []string{"\u200b", "\ufeff", "\u00a0", "\u2028", "\u3000", "\u0085", "\u180e"} {
		cases["leading "+ch] = ch + testRecipient
		cases["trailing "+ch] = testRecipient + ch
	}
	for name, in := range cases {
		if got, err := parseRecipient(in); err == nil {
			t.Errorf("%s: parseRecipient(%q) = %q, want error", name, in, got)
		}
	}
}
