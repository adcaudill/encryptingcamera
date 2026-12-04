# Architecture

## Overview

```
┌──────────────────────┐   QR: age1… recipient    ┌──────────────────────┐
│  Desktop CLI (Go)    │ ───────────────────────▶ │  iOS app (Swift)     │
│  - generate identity │                          │  - store recipient   │
│  - show QR + fpr     │                          │  - capture photo     │
│  - decrypt folder    │ ◀─────────────────────── │  - encrypt in memory │
└──────────────────────┘   .age files via any     │  - write ciphertext  │
                           transport (Files app,  └──────────────────────┘
                           USB, AirDrop, cloud…)
```

Two components, one repo:

```
design/   internal design docs (this folder)
ios/      iOS app (Swift, SwiftUI, AVFoundation, CryptoKit)
cli/      desktop CLI (Go, filippo.io/age)
docs/     user documentation site (GitHub Pages, encryptingcamera.com)
```

## Design principles

1. **The file format is plain age.** One capture → one standard age v1 file whose payload is the unmodified JPEG bytes as produced by the camera. `age -d -i key.txt photo.age > photo.jpg` must always work. No custom container, no lock-in.
2. **The phone only encrypts.** No private keys, no decryption code, no parsing of ciphertext.
3. **Minimal dependencies.** iOS uses Apple frameworks only. The CLI uses the reference age library.
4. **Transport-agnostic.** The phone produces a folder of `.age` files. The desktop consumes a folder of `.age` files. How they get from one to the other is the user's choice.

## Key exchange

- The desktop CLI generates an age X25519 identity (`AGE-SECRET-KEY-1…`) and derives the recipient (`age1…`).
- The CLI displays the recipient as a QR code in the terminal, along with its fingerprint.
- **QR payload:** the bare recipient string, with no wrapper or URI scheme, so any existing age key works. The CLI encodes the lowercase form (byte mode). An uppercased string would allow the smaller alphanumeric mode, so another tool may produce one: bech32 is case-insensitive, and the app accepts either case and stores it lowercased. Stock age only accepts lowercase recipients, so the lowercase form is canonical everywhere. Only surrounding ASCII whitespace is trimmed; any non-ASCII character (including invisible ones such as U+200B) causes rejection.
- The iOS app scans the QR code, validates the recipient (bech32 HRP `age`, checksum, 32-byte X25519 point), shows the fingerprint, and asks the user to confirm it matches the desktop.
- Adding or removing a key requires device-owner authentication (`LAPolicy.deviceOwnerAuthentication`: passcode, Face ID, or Touch ID), so someone handed the unlocked phone can't silently add their own key. A device with no passcode set isn't blocked, since there is nothing to authenticate against. This can't stop someone who knows or can compel the passcode; the desktop recipient check below covers that.
- **Key visibility.** The camera screen's key button shows a badge with the number of keys photos are encrypted to. Every key change after the first key setup records its date (`KeyChangeNoticeStore`, in UserDefaults), and the camera screen shows "Keys changed <date>" with the current key count until the user dismisses it; it survives relaunches. Removing every key and adding another still counts as a change. Someone who can change keys can also dismiss the notice, so it mostly helps when the phone is handed back. The badge and notice are controlled by the **Show key changes** option (on by default). Turning it off hides evidence of a key change, so it requires device-owner authentication like a key change itself; turning it on doesn't. Changes are recorded while it's off, so turning it back on shows them.
- The app supports **multiple recipients** (e.g. personal key + editor's key + offline backup key). Each file is encrypted to all configured recipients.
- **Desktop recipient check.** X25519 stanzas don't identify their recipient, but their number is visible. `ecam decrypt` counts the stanzas in each file's header (via a wrapping `age.Identity`, which sees every stanza; the header MAC covering them is verified afterwards, so the count is authenticated) and warns, exiting non-zero, when a file has more than `--recipients` (default 1). age file headers never contain grease or padding stanzas, so each stanza is a real key.

### Fingerprint

age does not define one, so we define it:

```
fingerprint = hex(SHA-256(lowercase recipient string))[0:20]
display     = 5 groups of 4 hex chars, e.g. "3f9a 0c12 77be 91d4 e605"
```

80 bits is plenty for a visual comparison against a key swap. Both apps must implement this identically; it is covered by shared test vectors.

## iOS app

**Target:** iOS 17+. SwiftUI + AVFoundation + CryptoKit. No third-party packages.

**Distribution:** Apple App Store.

### Capture pipeline

1. `AVCaptureSession` with `AVCapturePhotoOutput`, capturing JPEG (`AVVideoCodecType.jpeg`) for broad desktop compatibility. Live Photos, depth, portrait and segmentation mattes, and per-lens (constituent) photo delivery are explicitly disabled after every device change. No movie outputs.
   - **Cameras.** The back camera is the best virtual device available (triple, then dual-wide, dual, wide only). iOS picks the physical lens from the zoom factor, as in the system Camera app: lens buttons (e.g. 0.5 / 1× / 3) set the zoom, and pinch zooms between them. iOS may use a cropped wide lens instead of the telephoto, for example in low light. The front camera is the front wide-angle camera, not TrueDepth, which keeps depth features out entirely. Front photos are saved unmirrored. Every launch starts on the back camera at 1×; no camera choice is persisted.
   - **HDR gain maps.** iOS may add an HDR gain map to a capture: a small greyscale auxiliary image appended after the main JPEG and referenced by an MPF segment. It is part of the encrypted file, so nothing about plaintext at rest changes. `ecam decrypt --strip-metadata` removes it.
2. On shutter: `capturePhoto(with:delegate:)`. In `photoOutput(_:didFinishProcessingPhoto:error:)`, take `photo.fileDataRepresentation()` as in-memory `Data`.
3. Encrypt that `Data` in memory to all recipients (see *age encryption*).
4. Write the ciphertext atomically to `Documents/<random-uuid>.age` with `FileProtectionType.complete`.
5. Release the plaintext buffer. Overwrite buffers we own where possible (best effort).
6. Feedback to the user: shutter animation + capture counter. **No image preview in v1.** This avoids holding plaintext for display and removes a class of caching and snapshot risks.

### Plaintext hygiene rules

These are hard rules. Code review checks against them:

- Never link PhotoKit or request Photos permission. No `UIImageWriteToSavedPhotosAlbum`.
- Never use `UIImagePickerController`.
- Never request location permission (keeps GPS out of EXIF).
- Never write image bytes to disk unencrypted: no temp files, no `URLCache`, no `UIImage` caches, no debug dumps.
- Never put image data on the pasteboard.
- Cover the UI on `sceneWillResignActive`, so app-switcher snapshots contain no camera content. The cover is a separate window above everything (level `.alert + 1`) owned by `SceneDelegate`, so it also covers sheets, such as the QR scanner's live preview, and alerts. A view inside the SwiftUI hierarchy can't: presented sheets sit above it. Every camera session (capture and QR scanning) also stops when the scene isn't active.
- No logging of anything derived from image content. No analytics or crash-reporting SDKs.
- No networking code of our own.

Verification: `ios/App/Scripts/e2e-simulator.sh` (run in CI) runs captures on the simulator. The simulator has no camera, so it uses [static-sim-cam](https://github.com/adcaudill/static-sim-cam), a test-only injected library that fakes AVFoundation's capture stack: photos go through the app's real capture path (`CameraController`, the photo delegate, `fileDataRepresentation()`, encrypt, store), and the camera screen and QR scanner show a live preview. CI installs a pinned, hash-checked release. It checks that every file decrypts with the stock `age` CLI and is the simulated camera's frame, stored as an iPhone stores a portrait photo (sensor-orientation pixels and EXIF orientation 6). With static-sim-cam's iPhone metadata profile, it also checks a photo through to `ecam`: it displays upright, `ecam decrypt` names it by capture time, and `ecam decrypt --strip-metadata` removes GPS, capture time, camera, lens, and MakerNote while keeping the orientation. It checks that app-switcher snapshots (from the camera screen, and with a sheet open) show only the privacy cover or the blank launch screen (`snapshot_check.py`: one white or black background with any other pixels only in the small central box where the lock glyph sits). And it checks that no unencrypted image data exists anywhere in the app container (`leak_scan.py`): no JPEG, PNG, HEIF/HEIC/AVIF, TIFF, GIF, WebP, JPEG 2000, KTX, or ASTC signature at any offset of any file (KTX and ASTC are allowed only for the snapshots themselves), and no raw pixels of the simulated captures' canary color in any channel order, which catches uncompressed buffers that have no signature. Both checkers self-test on every run: the snapshot check must reject screenshots of the camera screen and the sheet, and the leak scan must find planted copies of a real capture in each format, including pixels decoded from it, while not flagging clean files. `ios/App/Scripts/ui-tests.sh` (also in CI) uses the same simulated camera with XCUITest to drive key setup through the real QR scanner: the fingerprint shown, owner authentication with simulated Face ID (passing and failing), a photo that decrypts with the scanned key, and refusal of secret keys, other codes, and keys with hidden characters. They also check photos in all four device orientations display upright with the EXIF orientation an iPhone writes, and that with a triple camera the lens buttons work and each lens's photos carry its EXIF. The fake replaces AVFoundation's own capture pipeline, so its internal buffers and caches, HDR gain maps, the full MakerNote, zoom cropping, and real lens behaviour are still checked on a physical device (see `ios/App/README.md`, "Simulated camera" and "Device testing"). The first device pass found that Xcode silently dropped `UIFileSharingEnabled` when it was set as a build setting, so the script now also checks the built app's Info.plist. A pass against a full device backup or filesystem image is still to do.

### Storage and transfer (v1: Files app)

- Ciphertext lives directly in the app's `Documents/` directory. `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` are set, so the files show up in the Files app ("On My iPhone → <App>"). From there the user can move them to any File Provider (iCloud Drive, Proton Drive, SMB, a USB drive), AirDrop them, or pull them via Finder over USB.
- The in-app share sheet ("Export all") offers the same for all captures at once.
- `Documents/` is marked `isExcludedFromBackup`, so ciphertext does not land in iCloud or computer backups by default.
- App state (recipients, settings) lives outside `Documents/` so it never appears in Files. Recipients are stored in the Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (not secret, but this prevents migration to other devices via backup and gives integrity against casual tampering). iOS currently keeps Keychain items when an app is deleted, so the public keys remain on the device after uninstalling (see THREAT_MODEL.md, "Public key residue after uninstall").
- **Delete after transfer:** "Delete all" in-app, plus an offer to delete the exported files after a share-sheet export completes. Both ask for confirmation.
- Filenames are random UUIDs. Capture time is in the EXIF inside the ciphertext. The CLI can rename on decrypt.
- **Hide capture times** (option, off by default): new captures get a fixed creation and modification date, 2001-01-01 00:00:00 UTC, set right after the atomic write. Turning the option on rewrites existing captures too; their real dates can't be restored. Captures are listed by date, then name, so the order stays stable. The inode change time and the directory's date-added can't be set by the app (see THREAT_MODEL.md, "Metadata leaks").
- **Options** live in UserDefaults (`SettingsStore`): nothing secret or image-derived, and deleted with the app. The options screen also has an About section (version, what the app does, that it never connects to the internet itself, and links that open in Safari).

Other transports (automatic iCloud sync, etc.) are deferred.

### age encryption (Swift, encrypt-only)

A small, self-contained module implementing only what is needed to *produce* age v1 files for X25519 recipients. Everything maps onto CryptoKit:

| age step | CryptoKit |
| --- | --- |
| 16-byte random file key (and all other randomness: ephemeral keys, payload nonce) | `SecRandomCopyBytes` |
| Ephemeral X25519 key, ECDH with recipient | `Curve25519.KeyAgreement` |
| Wrap key: HKDF-SHA256(shared, salt = ephemeral share ‖ recipient, info = `age-encryption.org/v1/X25519`) | `HKDF<SHA256>` |
| Wrap file key: ChaCha20-Poly1305, zero nonce | `ChaChaPoly` |
| Header MAC: HMAC-SHA256 keyed by HKDF(file key, info = `header`) | `HMAC<SHA256>`, `HKDF<SHA256>` |
| Payload: 16-byte nonce, key = HKDF(file key, salt = nonce, info = `payload`), STREAM with 64 KiB chunks, nonce = 11-byte BE counter ‖ last-chunk flag | `HKDF<SHA256>`, `ChaChaPoly` |

Also needed: a bech32 decoder (recipient parsing) and unpadded base64 for the header. Reject an all-zero ECDH shared secret, as the spec requires.

**Assurance:**

- CI interop test: Swift encrypts random payloads at every chunk boundary (empty, 64 KiB ± 1, multi-chunk, multi-MB) to multiple recipients, and the reference Go implementation (`filippo.io/age`) decrypts and compares. Fingerprints are cross-checked the same way.
- Known-answer tests: fixtures produced with a seeded RNG (package-internal, never reachable from the app) and verified with the Go implementation. Any change to the output bytes fails `swift test`.
- Unit tests for bech32 (BIP-173 vectors), recipient validation (wrong type, wrong length, low-order points, secret keys scanned by mistake), and header and payload structure.
- The C2SP CCTV age vectors exercise decryption, so they apply to the desktop side, not this module.
- The recipient/QR parser is the only code on the phone that handles untrusted input, so it gets two kinds of fuzzing. Apple's Swift toolchain doesn't support libFuzzer on macOS, so neither is coverage-guided:
  - **Randomized property tests** in `swift test` (seeded; tens of thousands of mutated and valid-checksum inputs on every run). Swift traps on out-of-bounds access and overflow, so memory-safety bugs crash the run.
  - **Differential fuzzing** against `filippo.io/age` (`Scripts/interop.sh fuzz-parse`; 50k inputs on every `interop.sh` run in CI, 1M by default when run directly). Most generated inputs carry a valid bech32 checksum, so they reach HRP, length, padding, and point validation. Swift must accept exactly what the reference accepts, apart from documented differences: uppercase is accepted, and low-order points are rejected at parse time rather than at wrap time. The harness was checked by planting bugs in the parser (mixed case allowed, padding check removed, low-order rejection removed); each was detected. It found one real issue: Foundation's whitespace trimming stripped U+200B, so a key with a hidden leading character was accepted. Trimming is now ASCII-only.

**Post-quantum readiness** (not built in v1):

- Recipient types sit behind an internal `RecipientType` protocol that produces stanzas, selected by bech32 HRP in `AgeRecipient.init`. Adding a hybrid ML-KEM-768 + X25519 recipient type later is a new conformer, not a refactor.
- The bech32 decoder must not enforce BIP-173's 90-character limit (age doesn't, and PQ recipients are much longer).
- The QR scanner and storage must handle recipients of a few KB.
- PQ will likely raise the minimum iOS version (CryptoKit ML-KEM requires iOS 26).

## Desktop CLI

**Language:** Go, using `filippo.io/age`. Single static binary for macOS, Windows, Linux.

**Name:** `ecam`.

| Command | Behavior |
| --- | --- |
| `ecam init` | Generate an X25519 identity and store it passphrase-encrypted (age scrypt, minimum 12 characters) in the OS config dir, or at `--identity <path>`. Never overwrites an existing identity |
| `ecam key` | Decrypt the identity, then print a terminal QR code of the recipient, the recipient, and its fingerprint. `--png <path>` also writes a QR image |
| `ecam decrypt --out <out-dir> <in-dir>` | Prompt for the passphrase once and decrypt every `.age` file. Optional `--strip-metadata`. Warns about files encrypted to more than `--recipients N` keys (default 1) |
| `ecam fingerprint <recipient>` | Compute the fingerprint for any recipient (verification helper) |

Notes:

- **Identity file:** a standard age-keygen identity encrypted with an age passphrase recipient, so `age -d -i identity.age photo.age` works with stock age and users never depend on `ecam` to recover photos. Only this one file exists. `ecam key` derives the public key from it (and so asks for the passphrase) rather than reading a separate public-key file that could drift from, or be swapped independently of, the private key.
- **Decrypt output:** named `<YYYYMMDD-HHMMSS>_<source name>.jpg` from the EXIF capture time, otherwise `<source name>.jpg` (`.bin` for non-JPEG content). Names are deterministic, so re-runs skip identical existing files. A differing existing file is reported as a failure and never overwritten. Each file is fully decrypted and authenticated in memory before anything is written, so a corrupt file never produces partial output. One failure doesn't stop the batch.
- **Stripped output names:** with `--strip-metadata`, each output is named with a fresh random UUID (`<uuid>.jpg`) instead. The usual name would reveal the capture time, and the source name matches the ciphertext file anyone along the transport may have seen, linking a published photo to that upload. Re-runs therefore write new copies. Non-JPEG content fails rather than being written unstripped into a directory the user expects to be clean.
- **Terminal output:** file names come from whatever delivered the files, so names, paths, and error text containing control characters or invalid UTF-8 are printed Go-quoted, never raw.
- **Metadata stripping** works on JPEG segments without re-encoding the image. It keeps JFIF, the ICC profile, the Adobe color-transform marker, all decoding tables and scan data, and the orientation (re-emitted as a minimal EXIF block with only that tag). It drops all other EXIF (GPS, capture time, device make/model/serial), XMP, MPF, IPTC/Photoshop, other APPn segments, comments, and everything after the primary image's EOI (iPhone gain maps and other secondary images, which carry their own metadata). The parser is fuzzed. It is built for the iOS app's baseline JPEGs: segments between the scans of a progressive JPEG, the JFIF thumbnail, and unusual markers aren't filtered. Hardening for other sources is tracked in [#3](https://github.com/adcaudill/encryptingcamera/issues/3).
- **Non-interactive use:** when stdin isn't a terminal, passphrases are read one per line from stdin.
- Because files are plain age, `age -d` remains a fully supported alternative. The CLI adds safe defaults and convenience.
- The iOS app captures JPEG only, so metadata stripping doesn't handle HEIC. It would need adding if HEIC capture is ever added.
- Hardware-backed identities (age plugins: YubiKey, Secure Enclave) are deferred. They need new recipient types on iOS.
- **Verification:** `cli/Scripts/e2e.sh` (run in CI) checks init/key/decrypt against the built binary. It confirms that `init` refuses to overwrite and a wrong passphrase is rejected, that the QR code decodes to the recipient, that files encrypted by stock age and by the Swift AgeEncrypt library both decrypt (and re-runs skip them), that stripping removes GPS and gives random names, that a file with an extra recipient is flagged with a non-zero exit (and accepted with `--recipients 2`), and that stock age can decrypt using `ecam`'s identity file.

## Decisions log

| # | Decision | Rationale |
| --- | --- | --- |
| D1 | Use age v1 as the file format and key format | Standard, audited, simple; enables a trivial desktop side and interoperability |
| D2 | Native Swift encrypt-only age on CryptoKit (no gomobile/uniffi) | Minimal binary and dependencies; phone never parses ciphertext; verified by vectors + interop |
| D3 | X25519 only in v1; architect for hybrid PQ later | Keep v1 small; PQ recipients add size/iOS-version costs |
| D4 | Photos only; no video | Safe video capture requires custom streaming encryption, and no viable path is planned |
| D5 | Files-app folder as the default (and v1-only) transport | Near-zero code, user picks a transport fitting their threat model, works with any desktop OS |
| D6 | QR payload is the bare `age1…` recipient | Interop with existing age keys; no proprietary format |
| D7 | No post-capture image preview in v1 | Avoids holding/displaying plaintext and related caching risk |
| D8 | Desktop CLI in Go with `filippo.io/age` | Reference implementation, easy static cross-compilation |
| D9 | Design docs in `design/`; `docs/` is the GitHub Pages user site | Keep internal design separate from user docs |
| D10 | Minimum iOS 17 | Nothing in v1 needs newer; covers most devices still receiving updates |
| D11 | Capture JPEG only | Universal desktop support and simple metadata stripping; HEIC can be added on demand |
| D12 | Distribute via the App Store | Widest reach and simplest install for the target users |
| D13 | Key changes require device-owner authentication; `ecam decrypt` flags files with more recipients than expected | An added key leaves the user's own key working, so nothing else would reveal it. Authentication stops casual access; the desktop check, on the trusted side, also catches a coerced passcode |
