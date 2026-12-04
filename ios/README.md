# iOS development

This folder holds the iOS side of the project: a camera app that encrypts every photo to the user's [age](https://age-encryption.org) public key the moment it's taken. The phone can never decrypt the photos; only the desktop holding the private key can.

Read [`design/THREAT_MODEL.md`](../design/THREAT_MODEL.md) and [`design/ARCHITECTURE.md`](../design/ARCHITECTURE.md) before making changes. Most decisions here follow from them.

## Structure

```
ios/
├── AgeEncrypt/            Swift package: encrypt-only age v1 on CryptoKit
│   ├── Sources/
│   │   ├── AgeEncrypt/              library shipped in the app
│   │   ├── AgeEncryptTestSupport/   seeded RNG for known-answer tests (not shipped)
│   │   └── ageenc/                  CLI wrapper for interop tests (not shipped)
│   ├── Tests/             unit + known-answer tests, fixtures
│   ├── Interop/           Go harness that checks output against filippo.io/age
│   └── Scripts/interop.sh
└── App/                   the ECam app
    ├── project.yml        XcodeGen project definition (the .xcodeproj is generated, not committed)
    ├── ECam/
    │   ├── App/           entry point, AppModel, SceneDelegate (privacy cover), simulator-only debug hooks
    │   ├── Camera/        CameraController (capture → encrypt → store), QRScanner, preview
    │   ├── Keys/          RecipientStore (public keys in the Keychain), owner authentication for key changes
    │   ├── Storage/       CaptureStore (.age files in Documents/)
    │   └── Views/         SwiftUI screens
    ├── ECamTests/
    ├── ECamUITests/       UI tests with a simulated camera (Scripts/ui-tests.sh)
    └── Scripts/           e2e-simulator.sh, ui-tests.sh, and their checkers
```

The two parts are deliberately separate. `AgeEncrypt` is a standalone package with no app or UIKit dependencies, so it can be built and tested with plain `swift test` on macOS and reviewed on its own. The app depends on it as a local package.

Each part has its own README with more detail: [`AgeEncrypt/README.md`](AgeEncrypt/README.md) and [`App/README.md`](App/README.md).

## Prerequisites

| Tool | Needed for | Install |
| --- | --- | --- |
| Xcode 16 or later | everything (iOS 17 SDK, Swift 6, Swift Testing) | Mac App Store |
| XcodeGen | generating `ECam.xcodeproj` | `brew install xcodegen` |
| age | end-to-end check (decrypts captures with the reference CLI) | `brew install age` |
| static-sim-cam 0.2+ | a simulated camera, so the simulator can capture photos and scan QR codes (recommended; CI requires it) | `brew install adcaudill/tap/static-sim-cam` |
| Go | the end-to-end check builds `ecam` to decrypt and strip photos from the app (CI requires it) | `brew install go` |
| Go | AgeEncrypt interop tests | `brew install go` |

There are no third-party Swift packages, and that's intentional (see "Rules" below).

## Building

```sh
cd ios/App
xcodegen                 # generates ECam.xcodeproj from project.yml
open ECam.xcodeproj
```

Run `xcodegen` again whenever you add, remove, or rename source files, or change `project.yml`. Make project changes in `project.yml`, never in Xcode's project settings: the generated project is overwritten on every run.

### Running on a device

The simulator has no camera, so real capture and QR scanning need a physical iPhone with Developer Mode enabled (Settings › Privacy & Security › Developer Mode).

`project.yml` sets the maintainer's team (`DEVELOPMENT_TEAM`) and uses automatic signing. To build, install, and launch from the command line:

```sh
xcodebuild -project ECam.xcodeproj -scheme ECam -destination 'id=<device udid>' \
  -derivedDataPath build -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
xcrun devicectl device install app --device <device udid> build/Build/Products/Debug-iphoneos/ECam.app
xcrun devicectl device process launch --device <device udid> com.encryptingcamera.ecam
```

`xcrun devicectl list devices` shows the UDID. The two `-allowProvisioning…` flags let Xcode register a new device and create the development profile; this needs your Apple account signed in under Xcode › Settings › Accounts.

**Contributors** without access to that team: add `DEVELOPMENT_TEAM=<your team id>` to the `xcodebuild` command, and use your own bundle identifier (for example `PRODUCT_BUNDLE_IDENTIFIER=com.yourname.ecam`), since `com.encryptingcamera.ecam` is registered to the maintainer's team. In Xcode, change both under *Signing & Capabilities*. Note that `xcodegen` resets them.

### Working in the simulator

The simulator has no camera. [static-sim-cam](https://github.com/adcaudill/static-sim-cam) provides one by injecting a library into test launches that fakes AVFoundation's capture stack, so the app captures photos and scans QR codes with no code changes. `App/README.md` ("Simulated camera") covers how to use it, and what still needs a device.

Debug simulator builds also include hooks for scripted testing:

- A **Simulate capture** button appears where the viewfinder would be when there's no camera.
- `-debugRecipient age1…` configures a key at launch, skipping the QR scan, fingerprint confirmation, and owner authentication.
- `-debugCameraCaptures N` takes N photos through the real capture path once the camera is running (needs a simulated camera).
- `-debugSimulateCaptures N` runs N simulated captures at launch, skipping the camera.
- `-debugPresentSheet keys|captures|addKey` opens that sheet at launch (used to check the privacy cover sits above sheets).

All of this is in `ECam/App/SimulatorDebug.swift` behind `#if DEBUG && targetEnvironment(simulator)`. It is compiled out of device and release builds. Keep any new debug-only behavior behind the same condition.

## Testing

| What | Command (from) | Covers |
| --- | --- | --- |
| AgeEncrypt unit tests | `swift test` (`ios/AgeEncrypt`) | bech32, recipient validation, format structure, known-answer fixtures, randomized parser property tests |
| AgeEncrypt interop | `Scripts/interop.sh` (`ios/AgeEncrypt`) | Swift output decrypts with the reference Go implementation at every chunk boundary; fingerprints match; 50k-input differential fuzz of the key parser |
| Key parser fuzzing | `Scripts/interop.sh fuzz-parse [-n N] [-seed S]` (`ios/AgeEncrypt`) | longer differential fuzz of the QR/key parser against `filippo.io/age` (1M inputs by default) |
| App unit tests | `xcodebuild -project ECam.xcodeproj -scheme ECam -destination 'platform=iOS Simulator,name=<iPhone>' test` (`ios/App`) | capture storage, Keychain storage, key changes require authentication, key change notice, options (hiding key changes needs authentication; hidden capture times), lens and zoom options, control rotation |
| UI tests | `Scripts/ui-tests.sh [udid]` (`ios/App`) | QR key setup through the real scanner with the simulated camera: fingerprint shown, owner authentication (simulated Face ID, pass and fail), a photo that decrypts with the scanned key, and refusal of secret keys, other codes, and keys with hidden characters; the options screen; photos upright in all four device orientations; lens buttons and each lens's EXIF |
| End-to-end check | `Scripts/e2e-simulator.sh [udid]` (`ios/App`) | fresh install → photos through the real capture path with a simulated camera (static-sim-cam) → each file decrypts with stock `age` and is the camera's frame, stored as an iPhone portrait photo; a photo with iPhone-style metadata displays upright, `ecam decrypt` names it by capture time, and `ecam --strip-metadata` removes GPS, capture time, camera, lens, and MakerNote; app-switcher snapshots (camera screen, and with the key scanner sheet open) show only the privacy cover; no image data in any common format, and no raw pixels of the captures' canary color, anywhere else in the container. Both checks self-test against planted leaks |

All of these except the long `fuzz-parse` run are in CI (`.github/workflows/age-encrypt.yml` and `ios-app.yml`) on changes under `ios/`; CI gets the 50k-input fuzz as part of `interop.sh`.

If you intentionally change AgeEncrypt's output bytes (this should be rare), the known-answer fixtures must be regenerated with `Scripts/interop.sh fixtures`, and that change needs careful review.

## Rules

These come from the threat model. Treat a violation as a security bug, not a style issue.

- **No plaintext at rest.** Image bytes exist only in memory, between `AVCapturePhoto.fileDataRepresentation()` and `Age.encrypt`. Only `.age` files are ever written. No temp files, caches, thumbnails, or debug dumps of image data.
- **No Photos, no location.** Never link PhotoKit, use `UIImagePickerController`, or add Photos or Location usage descriptions. Camera is the only permission.
- **No image previews.** Nothing displays a captured photo. The live viewfinder is the only image on screen.
- **Cover the UI when inactive.** `SceneDelegate` shows `PrivacyCover` in its own window above everything, sheets and alerts included, from `sceneWillResignActive`. Don't move the cover back into the SwiftUI view tree: presented sheets sit above it there. Every camera session must also stop whenever the scene isn't active (`RootView` for capture, `AddKeyView` for QR scanning); any new view that shows a camera preview must do the same.
- **Key changes need the owner.** Adding or removing a key goes through `AppModel`, which requires device-owner authentication (`OwnerAuthenticating`) and records the change for the camera screen's notice (`KeyChangeNoticeStore`). Don't add another path that changes keys.
- **The phone never decrypts.** No private keys, no decryption code, no parsing of ciphertext.
- **No third-party dependencies, analytics, crash reporting, or networking code.** Apple frameworks only.
- **No logging of anything derived from image content or keys.**

When a change touches capture, storage, or anything that displays or persists data, run `Scripts/e2e-simulator.sh`. Its snapshot and leak checks are automatic (PNG copies of the snapshots are left in its work directory if you want to look). Where it matters, also check on a device: the simulated camera replaces AVFoundation's capture stack, so AVFoundation's own buffers, rotation, lenses, and real photo metadata are only exercised on hardware (see `App/README.md`).
