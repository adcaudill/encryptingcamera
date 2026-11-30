package fingerprint

import (
	"strings"
	"testing"
)

// Shared vector with the iOS app (ios/AgeEncrypt RecipientTests.fingerprint).
// The recipient belongs to a public test key in
// ios/AgeEncrypt/Tests/AgeEncryptTests/Fixtures/identities.txt.
const (
	vectorRecipient   = "age16kknlx0u6j0zvyyc9u3pm282gvac29h5emrg8ap3sskn2n08guuq2yltsn"
	vectorFingerprint = "e949 c50c 3ee6 903b 653c"
)

func TestSharedVector(t *testing.T) {
	if got := Of(vectorRecipient); got != vectorFingerprint {
		t.Fatalf("Of = %q, want %q", got, vectorFingerprint)
	}
}

func TestCaseInsensitive(t *testing.T) {
	if Of(strings.ToUpper(vectorRecipient)) != vectorFingerprint {
		t.Fatal("uppercase recipient gives a different fingerprint")
	}
}
