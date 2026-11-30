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
| `ECam/App` | App entry point, `AppModel` (state and camera lifecycle), simulator-only debug hooks |
| `ECam/Camera` | `CameraController` (capture → encrypt → store), `QRScanner`, preview layer |
| `ECam/Storage` | `CaptureStore`: ciphertext files in `Documents/` (visible in the Files app) |
| `ECam/Keys` | `RecipientStore`: public keys in the Keychain |
| `ECam/Views` | SwiftUI screens |
| `ECamTests` | Unit tests |

Encryption comes from the local [`AgeEncrypt`](../AgeEncrypt) package.

## Plaintext hygiene

The rules are in `design/ARCHITECTURE.md`. Changes touching capture, storage, or anything that displays or persists data should be checked against them. In short: JPEG bytes exist only in memory between `fileDataRepresentation()` and `Age.encrypt`, and nothing but `.age` files is ever written.

## Testing

```sh
xcodebuild -project ECam.xcodeproj -scheme ECam \
  -destination 'platform=iOS Simulator,name=<an iPhone simulator>' test

Scripts/e2e-simulator.sh   # requires: brew install age
```

`e2e-simulator.sh` installs a fresh build, configures a throwaway key, and runs simulated captures through the real encrypt-and-store path. It then checks that each file decrypts with the stock `age` CLI, that no JPEG data exists anywhere else in the app container, and it exports the app-switcher snapshots for review.

The simulator has no camera. Debug simulator builds therefore show a **Simulate capture** button and accept two launch arguments: `-debugRecipient age1…` and `-debugSimulateCaptures N`. These are compiled out of device and release builds.

Still to verify on a physical device: real `AVCapturePhotoOutput` captures, QR scanning, and the app-switcher snapshot taken while the live preview is showing.
