// Interop harness: checks that the Swift AgeEncrypt output decrypts with the
// reference Go implementation (filippo.io/age).
//
//	go run . -ageenc PATH -fixtures DIR check     # random-payload interop + fixture verification
//	go run . -ageenc PATH -fixtures DIR fixtures  # (re)generate known-answer fixtures
//	go run . -ageenc PATH -fixtures DIR [-n N] [-seed S] fuzz-parse
//	                                              # differential fuzzing of the recipient parser
package main

import (
	"bufio"
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"filippo.io/age"
)

type katCase struct {
	Name       string `json:"name"`
	Seed       string `json:"seed"`
	Identities []int  `json:"identities"` // indexes into identities.txt
}

var (
	ageenc   = flag.String("ageenc", "", "path to the ageenc binary")
	fixtures = flag.String("fixtures", "", "path to the fixtures directory")
	fuzzN    = flag.Int("n", 1_000_000, "fuzz-parse: number of inputs")
	fuzzSeed = flag.Uint64("seed", 0, "fuzz-parse: RNG seed (0 = random)")
)

func main() {
	flag.Parse()
	if *ageenc == "" || *fixtures == "" || flag.NArg() != 1 {
		fatalf("usage: interop -ageenc PATH -fixtures DIR check|fixtures|fuzz-parse")
	}
	switch flag.Arg(0) {
	case "check":
		checkRandom()
		checkFingerprints()
		checkFixtures()
		if fuzzParse(50_000, randomSeed()) > 0 {
			fatalf("recipient parser differs from the reference")
		}
		fmt.Println("interop: OK")
	case "fixtures":
		makeFixtures()
	case "fuzz-parse":
		seed := *fuzzSeed
		if seed == 0 {
			seed = randomSeed()
		}
		if fuzzParse(*fuzzN, seed) > 0 {
			fatalf("recipient parser differs from the reference")
		}
	default:
		fatalf("unknown command %q", flag.Arg(0))
	}
}

// checkRandom encrypts random payloads at chunk boundaries to two fresh
// identities and decrypts with each one independently.
func checkRandom() {
	ids := []*age.X25519Identity{newIdentity(), newIdentity()}
	const chunk = 64 * 1024
	sizes := []int{0, 1, 16, chunk - 1, chunk, chunk + 1, 2 * chunk, 2*chunk + 1, 3*1024*1024 + 7}
	for _, size := range sizes {
		pt := make([]byte, size)
		rand.Read(pt)
		ct := runEncrypt(pt, "", ids...)
		for i, id := range ids {
			got := decrypt(ct, id)
			if !bytes.Equal(got, pt) {
				fatalf("size %d, identity %d: plaintext mismatch", size, i)
			}
		}
		fmt.Printf("  random size=%d: ok\n", size)
	}
}

// checkFingerprints compares the Swift fingerprint with the definition in
// design/ARCHITECTURE.md computed here.
func checkFingerprints() {
	for i := 0; i < 5; i++ {
		r := newIdentity().Recipient().String()
		for _, input := range []string{r, strings.ToUpper(r)} {
			out, err := exec.Command(*ageenc, "fingerprint", input).Output()
			if err != nil {
				fatalf("fingerprint: %v", err)
			}
			if got, want := strings.TrimSpace(string(out)), fingerprint(r); got != want {
				fatalf("fingerprint mismatch for %s: swift %q, go %q", input, got, want)
			}
		}
	}
	fmt.Println("  fingerprints: ok")
}

func fingerprint(recipient string) string {
	sum := sha256.Sum256([]byte(strings.ToLower(recipient)))
	h := hex.EncodeToString(sum[:10])
	return strings.Join([]string{h[0:4], h[4:8], h[8:12], h[12:16], h[16:20]}, " ")
}

// checkFixtures decrypts the committed known-answer ciphertexts with the
// committed identities and confirms Swift still reproduces them byte for byte.
func checkFixtures() {
	ids, cases := loadFixtures()
	for _, c := range cases {
		pt := readFile(c.Name + ".plain")
		ct := readFile(c.Name + ".age")
		for _, i := range c.Identities {
			if !bytes.Equal(decrypt(ct, ids[i]), pt) {
				fatalf("fixture %s: identity %d failed to decrypt", c.Name, i)
			}
		}
		if !bytes.Equal(runEncrypt(pt, c.Seed, pick(ids, c.Identities)...), ct) {
			fatalf("fixture %s: Swift output no longer matches", c.Name)
		}
		fmt.Printf("  fixture %s: ok\n", c.Name)
	}
}

func makeFixtures() {
	ids, cases := loadFixtures()
	for _, c := range cases {
		pt := readFile(c.Name + ".plain")
		ct := runEncrypt(pt, c.Seed, pick(ids, c.Identities)...)
		for _, i := range c.Identities {
			if !bytes.Equal(decrypt(ct, ids[i]), pt) {
				fatalf("fixture %s: generated file does not decrypt", c.Name)
			}
		}
		if err := os.WriteFile(filepath.Join(*fixtures, c.Name+".age"), ct, 0o644); err != nil {
			fatalf("%v", err)
		}
		fmt.Printf("  wrote %s.age\n", c.Name)
	}
}

func loadFixtures() ([]*age.X25519Identity, []katCase) {
	var ids []*age.X25519Identity
	sc := bufio.NewScanner(bytes.NewReader(readFile("identities.txt")))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		id, err := age.ParseX25519Identity(line)
		if err != nil {
			fatalf("identities.txt: %v", err)
		}
		ids = append(ids, id)
	}
	var cases []katCase
	if err := json.Unmarshal(readFile("kat.json"), &cases); err != nil {
		fatalf("kat.json: %v", err)
	}
	return ids, cases
}

func pick(ids []*age.X25519Identity, idx []int) []*age.X25519Identity {
	out := make([]*age.X25519Identity, len(idx))
	for i, j := range idx {
		out[i] = ids[j]
	}
	return out
}

func runEncrypt(pt []byte, seed string, ids ...*age.X25519Identity) []byte {
	var args []string
	if seed != "" {
		args = append(args, "--seed", seed)
	}
	for _, id := range ids {
		args = append(args, "-r", id.Recipient().String())
	}
	cmd := exec.Command(*ageenc, args...)
	cmd.Stdin = bytes.NewReader(pt)
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		fatalf("ageenc: %v", err)
	}
	return out
}

func decrypt(ct []byte, id age.Identity) []byte {
	r, err := age.Decrypt(bytes.NewReader(ct), id)
	if err != nil {
		fatalf("decrypt: %v", err)
	}
	pt, err := io.ReadAll(r)
	if err != nil {
		fatalf("decrypt: %v", err)
	}
	return pt
}

func newIdentity() *age.X25519Identity {
	id, err := age.GenerateX25519Identity()
	if err != nil {
		fatalf("%v", err)
	}
	return id
}

func readFile(name string) []byte {
	b, err := os.ReadFile(filepath.Join(*fixtures, name))
	if err != nil {
		fatalf("%v", err)
	}
	return b
}

func randomSeed() uint64 {
	var b [8]byte
	rand.Read(b[:])
	return binary.LittleEndian.Uint64(b[:])
}

func fatalf(format string, a ...any) {
	fmt.Fprintf(os.Stderr, "interop: "+format+"\n", a...)
	os.Exit(1)
}
