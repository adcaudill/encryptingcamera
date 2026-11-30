// Package passphrase reads passphrases from the terminal without echo, or
// from a single line of stdin when stdin is not a terminal (for scripting).
package passphrase

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"golang.org/x/term"
)

var ErrMismatch = errors.New("passphrases do not match")

var stdinReader *bufio.Reader

// Read prompts on stderr and reads one passphrase.
func Read(prompt string) (string, error) {
	fd := int(os.Stdin.Fd())
	if term.IsTerminal(fd) {
		fmt.Fprint(os.Stderr, prompt)
		b, err := term.ReadPassword(fd)
		fmt.Fprintln(os.Stderr)
		return string(b), err
	}
	if stdinReader == nil {
		stdinReader = bufio.NewReader(os.Stdin)
	}
	line, err := stdinReader.ReadString('\n')
	if err != nil && !(errors.Is(err, io.EOF) && line != "") {
		return "", fmt.Errorf("reading passphrase from stdin: %w", err)
	}
	return strings.TrimRight(line, "\r\n"), nil
}

// ReadNew prompts for a new passphrase twice and checks that they match.
func ReadNew() (string, error) {
	p1, err := Read("New passphrase: ")
	if err != nil {
		return "", err
	}
	p2, err := Read("Confirm passphrase: ")
	if err != nil {
		return "", err
	}
	if p1 != p2 {
		return "", ErrMismatch
	}
	return p1, nil
}
