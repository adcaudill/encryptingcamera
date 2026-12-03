# ECam: Encrypting Camera

ECam is an iPhone camera that encrypts every photo the moment it's taken, so the phone that took it can never show it again. Only your computer, which holds the private key, can decrypt the photos.

It's built for journalists, activists, human rights documenters, and anyone else who takes photos where their phone might be searched, seized, or forensically examined. If someone forces you to unlock your phone, they'll find encrypted files they can't open, and you can truthfully tell them you can't open them either.

> [!WARNING]
> **ECam is in early development and isn't ready for situations where your safety depends on it.** It hasn't had an independent security audit, it isn't in the App Store yet, and it has only been tested on a single iPhone model. See [Status](#status).

## How it works

1. **On your computer**, `ecam` creates a key pair. The private key stays on your computer, protected by a passphrase. `ecam` displays the public key as a QR code.
2. **On your iPhone**, the ECam app scans that QR code. You check that the fingerprint shown on the phone matches the one on your computer.
3. **When you take a photo**, ECam encrypts it in memory with your public key and saves only the encrypted file. The unencrypted photo is never written to the phone's storage, never touches your photo library, and never appears on screen after capture.
4. **To see your photos**, copy the encrypted files to your computer and decrypt them with `ecam`.

Encryption uses [age](https://age-encryption.org), a modern, well-reviewed file encryption format. Every photo is a standard age file, so you don't depend on ECam to get your photos back. The standard `age` tool can decrypt them too.

## What ECam protects against, and what it doesn't

**ECam is designed so that:**

- Someone who searches your unlocked phone can't view photos taken with ECam.
- A forensic examination of the phone finds only encrypted files. No unencrypted copies, thumbnails, or previews are stored, including the snapshot iOS takes for the app switcher.
- The phone has no ability to decrypt. There's no key on it to find, guess, or force you to reveal.
- Photos stay protected no matter how you move them: cloud storage, USB, AirDrop, or anything else.

**ECam does not:**

- **Hide that it's installed.** Someone searching your phone can see the app, and the encrypted files until you move them off. Under some regimes that alone may draw suspicion, or pressure to hand over the key on your computer.
- **Hide when or how many photos you took.** The number of files and their sizes are visible, and so are their timestamps unless you turn on **Hide capture times** in Options. That gives every photo file the same date, but some system timestamps can't be changed and a forensic examination may still find them.
- **Protect a compromised phone.** Malware or a compromised operating system can see what the camera sees before ECam encrypts it.
- **Protect your computer.** Anyone with your computer's key file and your passphrase can decrypt every photo. Decrypted photos on your computer are ordinary files.
- **Silence the shutter everywhere.** The shutter sound follows the phone's silent switch, but in some countries, such as Japan and South Korea, iOS always plays it and apps can't turn it off.
- **Prove where a photo came from.** Photos are encrypted, not signed. Your public key isn't secret (it's on your phone), so anyone who has it can create a file that `ecam` decrypts just like a real photo. Don't treat a decrypted file as proof it came from your phone. This cuts both ways: an encrypted file doesn't prove you took the photo either, since anyone with your public key could have made it.
- **Remove your public key when the app is deleted.** iOS keeps the public key you set up after ECam is deleted, where a forensic examination can find it and link the phone to the key on your computer. It's only the public key, so it can't decrypt anything. Erasing the phone (Settings › General › Transfer or Reset iPhone › Erase All Content and Settings) removes it.
- **Protect against future quantum computers** (yet). Support for post-quantum keys is planned.

The full analysis is in [`design/THREAT_MODEL.md`](design/THREAT_MODEL.md).

## Getting started

### 1. Install `ecam` on your computer

`ecam` runs on macOS, Windows, and Linux. Until prebuilt downloads are available, install it with [Go](https://go.dev/dl/) 1.26 or later:

```sh
go install github.com/adcaudill/encryptingcamera/cli/cmd/ecam@main
```

### 2. Create your key

```sh
ecam init
```

You'll be asked for a passphrase of at least 12 characters. Choose a strong one. **Back up the key file and remember the passphrase.** If you lose either one, nobody can recover photos encrypted to that key, including you. `ecam init` prints where the key file is stored.

### 3. Install the app and add your key

ECam isn't in the App Store yet. For now it has to be built from source with Xcode; see [`ios/README.md`](ios/README.md).

On your computer, run:

```sh
ecam key
```

This asks for your passphrase, then shows a QR code and a fingerprint such as `e949 c50c 3ee6 903b 653c`. In the app, tap **Scan public key** and point it at the QR code. **Check that the fingerprint on the phone matches the one on your computer exactly** before you confirm. If it doesn't match, someone may have swapped the QR code, and your photos would be encrypted to their key instead of yours.

Adding or removing a key asks for your passcode, Face ID, or Touch ID, so someone else holding your unlocked phone can't quietly add their own key. The key button on the camera screen shows how many keys photos are encrypted to, and after any change the camera screen shows when the keys changed until you dismiss it. If you see a change you didn't make, tap **Review keys** and remove any key you don't recognize. You can turn this off in **Options** (the gear button), which also asks for your passcode, Face ID, or Touch ID.

### 4. Take photos

Use the app like any camera. There's no preview after you take a photo; that's deliberate. The counter in the corner shows how many encrypted photos are waiting on the phone.

### 5. Move photos to your computer

Encrypted photos appear in the iOS **Files** app under **On My iPhone › ECam**. You can also tap the counter and choose **Export all**. Either way, you can send them anywhere: AirDrop, iCloud Drive or another cloud service, a USB drive, or your computer over a cable. They're encrypted, so the route you use doesn't need to be trusted.

Once you've confirmed the photos arrived safely, delete them from the phone. ECam offers to do this after an export.

### 6. Decrypt on your computer

```sh
ecam decrypt --out ~/Pictures/ecam ./ecam-files
```

This decrypts every `.age` file in `./ecam-files`, names each photo by the time it was taken, and never overwrites existing files. Running it again on the same folder skips photos already decrypted.

`ecam` also checks how many keys each photo was encrypted to. If any photo was encrypted to more keys than you set up, it warns you: someone may have added their own key to your phone, and could decrypt those photos. If you set up more than one key on purpose (for example, a backup key), add `--recipients N`, where N is the number of keys in the app.

**Before sharing a photo**, remove its metadata:

```sh
ecam decrypt --strip-metadata --out ~/Pictures/ecam-clean ./ecam-files
```

This removes GPS location, capture time, device model, serial numbers, and other hidden data that could identify you, your sources, or where you were. The photo itself is unchanged, and its orientation is kept. Each photo also gets a new random file name, so the name doesn't reveal when it was taken or which encrypted file it came from.

### Decrypting without `ecam`

Your key file is a standard passphrase-protected age identity, so the [age](https://age-encryption.org) tool can decrypt photos directly:

```sh
age -d -i path/to/identity.age photo.age > photo.jpg
```

## Status

| Part | State |
| --- | --- |
| Encryption (age, on the iPhone) | Done. Tested against the reference age implementation; the key parser is fuzzed |
| iPhone app | Working. Tested on an iPhone 13 Pro Max (iOS 27): capture, key setup, Files app access, export, and checks that no unencrypted image data is stored. Not yet in the App Store |
| `ecam` desktop tool | Working on macOS, Linux, and Windows |
| Independent security audit | Not yet done |

Planned: testing on more devices, App Store release, prebuilt `ecam` downloads, and post-quantum keys.

## Security

To report a security problem, please use GitHub's private vulnerability reporting. Don't open a public issue. See [SECURITY.md](SECURITY.md).

## Contributing

Developer documentation:

- [`design/`](design/): threat model and architecture. Read these first.
- [`ios/README.md`](ios/README.md): building and testing the iOS app and its encryption library.
- [`cli/README.md`](cli/README.md): the `ecam` desktop tool.

## License

MIT. See [LICENSE](LICENSE).
