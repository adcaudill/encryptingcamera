# ECam iOS app

A minimal camera that encrypts every photo to your age public key the moment it's taken. See [`design/`](../../design) for the threat model and architecture.

## Building

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and isn't committed:

```sh
brew install xcodegen
cd ios/App
xcodegen
open ECam.xcodeproj
```

Run `xcodegen` again after adding or removing source files.

## Layout

| Path | Contents |
| --- | --- |
| `ECam/App` | App entry point, `AppModel` (state and camera lifecycle), `SceneDelegate` (app-switcher privacy cover), simulator-only debug hooks |
| `ECam/Camera` | `CameraController` (capture → encrypt → store), `QRScanner`, preview layer |
| `ECam/Storage` | `CaptureStore`: ciphertext files in `Documents/` (visible in the Files app) |
| `ECam/Keys` | `RecipientStore`: public keys in the Keychain. `OwnerAuthentication`: passcode / Face ID / Touch ID check before a key change |
| `ECam/Views` | SwiftUI screens |
| `ECamTests` | Unit tests |
| `Icon` | App icon source (`glyph.svg.in`) and `make-icons.sh`, which generates the light, dark, and tinted icons in `ECam/Assets.xcassets` (requires `brew install librsvg`) |

Encryption comes from the local [`AgeEncrypt`](../AgeEncrypt) package.

## Plaintext hygiene

The rules are in `design/ARCHITECTURE.md`. Changes touching capture, storage, or anything that displays or persists data should be checked against them. In short: JPEG bytes exist only in memory between `fileDataRepresentation()` and `Age.encrypt`, and nothing but `.age` files is ever written.

## Testing

```sh
xcodebuild -project ECam.xcodeproj -scheme ECam \
  -destination 'platform=iOS Simulator,name=<an iPhone simulator>' test

Scripts/e2e-simulator.sh   # requires: brew install age
```

`e2e-simulator.sh` installs a fresh build, configures a throwaway key, and runs simulated captures through the real encrypt-and-store path. It then checks:

- each file decrypts with the stock `age` CLI;
- the app-switcher snapshots, taken once from the camera screen and once with the key scanner sheet open (the cover must sit above sheets too), show only the privacy cover or the blank launch screen (`Scripts/snapshot_check.py`);
- no unencrypted image data exists anywhere else in the app container (`Scripts/leak_scan.py`): no JPEG, PNG, HEIF/HEIC/AVIF, TIFF, GIF, WebP, JPEG 2000, KTX, or ASTC data at any offset, and no raw pixels of the canary color that fills simulated captures (`AppModel.simulatedCaptureCanary`), so an uncompressed pixel buffer is caught even without a file signature.

Both checkers self-test on every run against planted leaks and real screenshots, so a checker that stops working fails the run instead of passing silently.

The simulator has no camera. Debug simulator builds therefore show a **Simulate capture** button and accept three launch arguments: `-debugRecipient age1…` (configures a key without the scan, confirmation, or authentication), `-debugSimulateCaptures N`, and `-debugPresentSheet keys|captures|addKey`. These are compiled out of device and release builds.

**Device testing.** The simulator can't exercise real captures, QR scanning, or the app-switcher snapshot taken over a live camera preview. These were verified on an iPhone 13 Pro Max running iOS 27.2.1 by copying the app's data container off the device with `xcrun devicectl device copy from --domain-type appDataContainer`. The checks were:

- Only `.age` files contain image data, and they're unreadable while the phone is locked.
- Every capture decrypts with `ecam` and displays upright in all four orientations.
- The app-switcher snapshots contain only the lock cover. On devices, iOS stores these as ASTC textures in an Apple-specific container that macOS can't open. Counting constant-colour ASTC blocks shows whether a snapshot is a flat cover (about 99.9% constant) or camera content (almost none constant).
- `ecam decrypt --strip-metadata` removes device, lens, software, capture time, time zone, and Apple MakerNote metadata from real captures and keeps orientation. It also removes the HDR gain map that iOS appends to some captures.
- Camera switching: EXIF lens data shows which physical camera took each photo (ultra wide, wide, front). Each shot produces exactly one JPEG. Front-camera photos are saved unmirrored (text reads correctly).

Repeat these checks after changes to capture, storage, or anything that displays content.
