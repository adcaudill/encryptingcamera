# ecam

The desktop side of ECam. It creates and holds your private key, shows the public key as a QR code for the iOS app to scan, and decrypts the photos you copy off the phone.

## Install

```sh
go install github.com/adcaudill/encryptingcamera/cli/cmd/ecam@main
```

Requires Go 1.25 or later. Builds for macOS, Linux, and Windows.

## Usage

```sh
ecam init                                # create your key (asks for a passphrase, 12+ characters)
ecam key                                 # show the QR code + fingerprint to scan with the app
ecam decrypt --out ~/Photos/ecam ./captures              # decrypt every .age file in ./captures
ecam decrypt --strip-metadata --out ./clean ./captures   # ...and remove EXIF/GPS/device metadata
ecam decrypt --recipients 2 --out ~/Photos/ecam ./captures  # you set up 2 keys in the app
ecam fingerprint age1...                 # fingerprint of any public key
```

When you add the key in the iOS app, check that the fingerprint shown on the phone matches the one `ecam key` prints. A mismatch means the QR code isn't yours.

### Where the key lives

By default the key is stored at `ecam/identity.age` in your OS config directory: `~/Library/Application Support` on macOS, `%AppData%` on Windows, and `~/.config` on Linux. Use `--identity PATH` to keep it elsewhere, such as on an encrypted USB drive.

The file is a standard passphrase-encrypted age identity, so you never depend on `ecam` to get your photos back:

```sh
age -d -i identity.age photo.age > photo.jpg
```

**Back up this file and remember the passphrase.** Without both, photos encrypted to the key can't be recovered by anyone.

### Decrypting

- Output files are named `<capture time>_<original name>.jpg` when the photo has an EXIF capture time, and `<original name>.jpg` otherwise.
- Existing files are never overwritten. Re-running over the same folder skips photos already decrypted.
- Each file is fully authenticated before anything is written, so a damaged file never produces partial output. One bad file doesn't stop the rest.
- `--strip-metadata` removes EXIF (including GPS location, capture time, and device details), XMP, IPTC, comments, and embedded secondary images. It keeps the color profile and orientation, so the photo still looks right. The image data itself isn't re-encoded. Use this before sharing a photo.
  - Stripped photos are named with a new random UUID, so the name doesn't reveal the capture time or which encrypted file the photo came from. Running it again writes new copies.
  - It only handles JPEG, which is what the iOS app produces. Any other content fails with an error rather than being written unstripped.
- **Recipient check.** `ecam` counts the keys each file is encrypted to. If a file is encrypted to more than you expect, it prints a warning and exits with status 1 (the file is still decrypted). An extra key means someone may have added their own key to your phone; check every fingerprint in the app's key list against `ecam key`. The default is 1; if you set up more than one key in the app on purpose, pass `--recipients N`.
- File names containing control characters (for example terminal escape sequences) are printed escaped.

Decrypted photos are ordinary files on your computer. Protecting them from there is up to you.

### Scripting

When stdin isn't a terminal, passphrases are read one per line from stdin.

## Development

```sh
go test ./...                  # unit tests
go test -fuzz=FuzzStrip ./internal/jpegmeta   # fuzz the JPEG parser
Scripts/e2e.sh                 # end-to-end checks against the built binary
```

`Scripts/e2e.sh` requires `age`. It also uses `zbarimg` (`brew install zbar`) to check that the QR code decodes, and `swift` to check that photos encrypted by the iOS app's encryption library decrypt correctly. Each of those checks is skipped if its tool isn't installed.

| Package | Contents |
| --- | --- |
| `cmd/ecam` | command-line interface |
| `internal/identity` | creating and loading the passphrase-protected key |
| `internal/decrypt` | batch decryption, output naming, no-overwrite writes |
| `internal/jpegmeta` | reading capture time and orientation; stripping metadata without re-encoding |
| `internal/fingerprint` | the key fingerprint shared with the iOS app |
| `internal/qrcode` | terminal and PNG QR codes |
| `internal/passphrase` | passphrase prompts |
