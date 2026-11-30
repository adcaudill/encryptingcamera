// Package fingerprint implements the recipient fingerprint shared with the
// iOS app (see design/ARCHITECTURE.md):
//
//	hex(SHA-256(lowercase recipient string))[0:20], in 5 groups of 4
package fingerprint

import (
	"crypto/sha256"
	"encoding/hex"
	"strings"
)

// Of returns the display fingerprint for an age recipient string, e.g.
// "e949 c50c 3ee6 903b 653c". The input is lowercased first, so either case
// gives the same result.
func Of(recipient string) string {
	sum := sha256.Sum256([]byte(strings.ToLower(recipient)))
	h := hex.EncodeToString(sum[:10])
	return strings.Join([]string{h[0:4], h[4:8], h[8:12], h[12:16], h[16:20]}, " ")
}
