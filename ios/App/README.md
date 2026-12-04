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
| `ECam/App` | App entry point, `AppModel` (state and camera lifecycle), `SettingsStore` (options, in UserDefaults), `SceneDelegate` (app-switcher privacy cover), simulator-only debug hooks |
| `ECam/Camera` | `CameraController` (capture → encrypt → store), `QRScanner`, preview layer |
| `ECam/Storage` | `CaptureStore`: ciphertext files in `Documents/` (visible in the Files app) |
| `ECam/Keys` | `RecipientStore`: public keys in the Keychain. `OwnerAuthentication`: passcode / Face ID / Touch ID check before a key change. `KeyChangeNotice`: when keys last changed, for the camera screen's notice |
| `ECam/Views` | SwiftUI screens, including `SettingsView` (options and About) |
| `ECamTests` | Unit tests |
| `ECamUITests` | UI tests with a simulated camera (run with `Scripts/ui-tests.sh`) |
| `Icon` | App icon source (`glyph.svg.in`) and `make-icons.sh`, which generates the light, dark, and tinted icons in `ECam/Assets.xcassets` (requires `brew install librsvg`) |

Encryption comes from the local [`AgeEncrypt`](../AgeEncrypt) package.

## Plaintext hygiene

The rules are in `design/ARCHITECTURE.md`. Changes touching capture, storage, or anything that displays or persists data should be checked against them. In short: JPEG bytes exist only in memory between `fileDataRepresentation()` and `Age.encrypt`, and nothing but `.age` files is ever written.

## Testing

```sh
xcodebuild -project ECam.xcodeproj -scheme ECam \
  -destination 'platform=iOS Simulator,name=<an iPhone simulator>' test

Scripts/e2e-simulator.sh   # requires: brew install age adcaudill/tap/static-sim-cam
Scripts/ui-tests.sh        # same requirements
```

### UI tests

`Scripts/ui-tests.sh` runs `ECamUITests` (XCUITest) against the real QR scanner, with the simulated camera showing a generated QR code. Each scenario sets its own code and starts from a fresh install with an empty keychain. Owner authentication goes through simulated Face ID, which the script enrolls and the tests answer.

| Scenario | Checks |
| --- | --- |
| A valid key | The fingerprint shown matches the key's (computed in the test from its definition, not with the app's code). Confirming and a matching face add the key. A photo taken with the shutter decrypts with the matching private key (checked by the script with stock `age`) |
| A valid key, Face ID fails | After repeated non-matching faces and Cancel, the app says the key wasn't added, and no key exists |
| A secret key | Refused with the "That's a secret key" warning |
| Another QR code (a URL) | Refused as not a valid key |
| A key with a hidden U+200B | Refused as not a valid key |
| "Doesn't match", then Cancel | No key is added |
| Options (`OptionsUITests`, starts with a key via `-debugRecipient`) | Defaults (key changes shown, capture times not hidden) and the version in About. Turning key changes off with a matching face removes the key count from the camera screen; turning it back on needs no prompt; a failed Face ID leaves it on with an explanation. Hiding capture times needs no prompt |
| Orientation (`CameraUITests`, orientation grid) | A photo in each device orientation (portrait, landscape left, landscape right, upside down). The script checks each displays upright, with EXIF orientation 6, 1, 3, 8 as an iPhone's back camera writes |
| Lenses (`CameraUITests`, `--lenses ultrawide,wide,tele`) | The 0.5 / 1 / 3 lens buttons appear and become active when tapped. The script checks photos taken at 0.5, 3, and 1 carry the ultra wide (2.22 mm), telephoto (9 mm), and wide (6.765 mm) lens in their EXIF |

Face ID locks out after five failed attempts until a successful match, and the lockout carries over between scenarios. Scenarios that fail Face ID should come after one that passes it, or at the end.

The tests need the simulated camera, so they have their own scheme (`ECamUITests`). To run some of them: `UI_TESTS="testScanningASecretKeyIsRefused testDoesntMatchAddsNoKey" Scripts/ui-tests.sh`. Without static-sim-cam the script skips, unless `REQUIRE_SIM_CAMERA=1` (CI).

### Simulated camera

The simulator has no camera. [static-sim-cam](https://github.com/adcaudill/static-sim-cam) gives it one: an injected library that fakes AVFoundation's capture devices, session, preview layer, photo output, and QR metadata output, showing a still image, test pattern, solid colour, or generated QR code. ECam needs no changes to use it. Only test launches load it; it is never part of an ECam build.

`e2e-simulator.sh` uses it when it's installed (or `STATIC_SIM_CAM=/path/to/static-sim-cam`); CI installs a pinned release and sets `REQUIRE_SIM_CAMERA=1`. Without it, the script falls back to simulated captures that skip the camera and says so.

To try the app with a camera by hand:

```sh
static-sim-cam set qr:age1… --device <udid>   # the public key `ecam key` prints; or pattern:grid, image:photo.jpg
static-sim-cam launch com.encryptingcamera.ecam --grant-camera --device <udid>
# tap Scan public key: the scanner reads the QR code; change the source any time with `set`
```

What it does and doesn't cover:

| Covered in the simulator | Still needs a device |
| --- | --- |
| The real capture path: `CameraController`, the photo delegate, `fileDataRepresentation()`, encrypt, store | AVFoundation's own buffers, caches, and temp files (the fake replaces AVFoundation's capture stack, so they never exist in the simulator) |
| App-switcher snapshots over a live preview, on the camera screen and the QR scanner sheet | HDR gain maps (static-sim-cam doesn't add them), and the full breadth of a real MakerNote (its iPhone profile writes a representative subset) |
| QR scanning and key setup, including owner authentication with simulated Face ID (UI tests) | Zoom applied to pixels (static-sim-cam stores the zoom factor and picks the lens from it, but doesn't crop frames), and real lens behaviour such as a cropped wide lens in low light |
| Rotation: photos in all four device orientations display upright with the EXIF orientation an iPhone writes (UI tests), and controls stay upright | File protection while the phone is locked |
| Lens buttons with a triple camera, and the EXIF lens of photos taken at each (UI tests) | Dense QR codes read through a real camera (static-sim-cam reports generated codes' payloads without decoding an image) |
| iPhone-style photo metadata (GPS, capture time, camera, lens, MakerNote) through `ecam decrypt` and `--strip-metadata` (end-to-end check) | |
| Front/back camera switching | |

These need static-sim-cam 0.2 or later.

### What the end-to-end check verifies

`e2e-simulator.sh` installs a fresh build, configures a throwaway key, and takes three photos. With the simulated camera, it shows the canary colour and the photos go through the real capture path (`-debugCameraCaptures`). It then checks:

- each file decrypts with the stock `age` CLI, and is the camera's 1440x1920 frame stored as an iPhone stores a portrait photo (1920x1440 pixels, EXIF orientation 6), so the camera path really ran;
- a photo of an orientation grid with iPhone-style metadata (`--photo-metadata iphone-location`) displays upright; `ecam decrypt` names it by its capture time; and `ecam decrypt --strip-metadata` removes GPS, capture time, camera, lens, and MakerNote while keeping it upright (needs Go to build `ecam`). `Scripts/photo_info.swift` reads the photos' orientation, displayed corners, and metadata;
- the app-switcher snapshots, taken once from the camera screen and once with the key scanner sheet open (the cover must sit above sheets too), show only the privacy cover or the blank launch screen (`Scripts/snapshot_check.py`);
- no unencrypted image data exists anywhere else in the app container (`Scripts/leak_scan.py`): no JPEG, PNG, HEIF/HEIC/AVIF, TIFF, GIF, WebP, JPEG 2000, KTX, or ASTC data at any offset, and no raw pixels of the canary color that fills every capture (`AppModel.simulatedCaptureCanary`; the script sets the simulated camera to it), so an uncompressed pixel buffer is caught even without a file signature.

Both checkers self-test on every run against planted leaks and real screenshots, so a checker that stops working fails the run instead of passing silently.

Debug simulator builds also show a **Simulate capture** button when there's no camera, and accept these launch arguments: `-debugRecipient age1…` (configures a key without the scan, confirmation, or authentication), `-debugCameraCaptures N` (take N photos through the real capture path once the camera runs), `-debugSimulateCaptures N` (captures that skip the camera), and `-debugPresentSheet keys|captures|addKey`. These are compiled out of device and release builds.

**Device testing.** The items in the right-hand column above need a physical iPhone. Some of the checks below are now also covered in the simulator (orientation, lens EXIF, metadata stripping), but only a device exercises the real camera stack. These checks were done on an iPhone 13 Pro Max running iOS 27.2.1 by copying the app's data container off the device with `xcrun devicectl device copy from --domain-type appDataContainer`. The checks were:

- Only `.age` files contain image data, and they're unreadable while the phone is locked.
- Every capture decrypts with `ecam` and displays upright in all four orientations.
- The app-switcher snapshots contain only the lock cover. On devices, iOS stores these as ASTC textures in an Apple-specific container that macOS can't open. Counting constant-colour ASTC blocks shows whether a snapshot is a flat cover (about 99.9% constant) or camera content (almost none constant).
- `ecam decrypt --strip-metadata` removes device, lens, software, capture time, time zone, and Apple MakerNote metadata from real captures and keeps orientation. It also removes the HDR gain map that iOS appends to some captures.
- Camera switching: EXIF lens data shows which physical camera took each photo (ultra wide, wide, front). Each shot produces exactly one JPEG. Front-camera photos are saved unmirrored (text reads correctly).

Repeat these checks after changes to capture, storage, or anything that displays content.
