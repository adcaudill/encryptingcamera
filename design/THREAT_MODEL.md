# Threat Model

## Purpose

Let a person take photos on an iPhone such that the phone itself can never show those photos again. Each photo is encrypted on capture to a public key whose private half lives only on a separate (desktop) machine. If the phone is seized and inspected, it holds nothing that can be decrypted with anything on the phone or anything the user can unlock on the phone.

## Users

Journalists, activists, human rights documenters, and others who:

- capture images in places where their device may be inspected, seized, or forensically imaged;
- may be coerced into unlocking the device;
- may be targeted by state-level adversaries.

## Assets

| Asset | Where it exists |
| --- | --- |
| Photo plaintext | Phone RAM only (briefly); desktop after decryption |
| Ciphertext (`.age` files) | Phone (until transferred/deleted), transport medium, desktop |
| Private key (age identity) | Desktop only, passphrase-encrypted at rest |
| Public key (age recipient) | Phone, desktop. Not secret, but integrity matters |
| Metadata (count, timing, size of captures) | Phone filesystem, transport medium |

## Adversaries

1. **Device inspector (primary).** Border agents, police, or military with physical access to the unlocked phone, or able to coerce the user into unlocking it. May browse the Photos app, the Files app, and the app itself.
2. **Forensic examiner.** Uses commercial extraction tools (e.g. Cellebrite, GrayKey) to obtain a full filesystem image, potentially of a device in the After-First-Unlock state. Looks for caches, snapshots, temp files, thumbnails, logs, and backups.
3. **Cloud / transport observer.** A cloud provider, or a government compelling one, that can see stored files and their metadata. In some regions the cloud operator is state-linked.
4. **Key substitution attacker.** Has brief access to the phone and replaces the stored public key with their own, so that future captures are readable by them.

## Security goals

- **G1. No plaintext at rest on the phone.** Image data is never written to persistent storage unencrypted: no Photos library, no temp files, no thumbnails, no caches, no app-switcher snapshots that contain image content.
- **G2. The phone cannot decrypt.** No private key material ever exists on the phone. The user can truthfully say they are unable to decrypt the images on the device.
- **G3. Standard, auditable cryptography.** Ciphertext is a standard [age](https://age-encryption.org/v1) file. Anyone can decrypt it with stock `age` and the private key. No custom cryptographic constructions.
- **G4. Transport is untrusted.** Ciphertext may pass through any medium (cloud, USB, AirDrop) without weakening confidentiality.
- **G5. Key substitution is detectable.** Both apps display a key fingerprint so the user can verify the phone is encrypting to the right key. Adding or removing a key on the phone requires device-owner authentication, and `ecam decrypt` flags any file encrypted to more keys than the user set up.
- **G6. Minimal attack surface on the phone.** The phone only encrypts and never parses ciphertext. No third-party SDKs, no analytics, no network code of our own.

## Non-goals / not protected

Be explicit with users about these:

- **The app's presence is visible.** An inspector can see the app is installed and that encrypted files exist (until they are transferred and deleted). This may itself draw suspicion or lead to coercion aimed at the desktop key. We do not provide deniability in v1.
- **Metadata leaks.** The number of captures and their approximate sizes are visible to anyone who can see the ciphertext files, and so are their approximate capture times (file timestamps) by default. The optional **Hide capture times** setting gives every capture a fixed creation and modification date (and rewrites existing ones when turned on). It can't change file-system timestamps the app has no API for (the inode change time, the date a file was added to its directory), so it defeats casual inspection and most transports but not necessarily a forensic examiner. Transports may also record their own times.
- **A compromised phone.** Malware on the device, or a compromised OS, can read camera frames before we encrypt them.
- **Live capture.** Someone watching the screen, or a camera pointed at the user, sees what is being photographed.
- **Compromise of the desktop key.** If the private key and its passphrase are obtained, all photos encrypted to it can be decrypted. There is no forward secrecy.
- **RAM extraction.** Plaintext exists briefly in process memory during capture. Swift gives limited control over zeroing memory, so wiping is best effort. iOS does not swap to disk, which limits this.
- **Plaintext on the desktop after decryption.** Once decrypted, protecting the files is the user's job. The CLI helps (metadata stripping, explicit output directory) but cannot enforce it.
- **Harvest-now-decrypt-later by a quantum-capable adversary.** v1 uses X25519 recipients only. The design leaves room for adding hybrid post-quantum recipients later (see ARCHITECTURE.md).
- **User screenshots / screen recording.** We cannot prevent the user from capturing the preview themselves.
- **Authenticity of photos.** age provides confidentiality, not origin authentication, and the public key is not secret (it can be read from the phone). Anyone who has it can create an `.age` file that `ecam decrypt` accepts exactly like a real capture, with any image and EXIF they choose, and plant it in the capture folder or along the transport. A decrypted file is not proof that it came from the user's phone, and users who rely on photos as evidence should know this. The flip side is deniability: the existence of a ciphertext encrypted to a key doesn't prove its holder took the photo, since anyone with the public key could have produced it.
- **Public key residue after uninstall.** Recipients are stored in the Keychain, and iOS currently keeps an app's Keychain items when the app is deleted. Deleting ECam therefore leaves the configured public key(s) on the device, where a forensic examiner can find them and link the phone to the desktop key. The key is not secret, so this reveals no photo content. Erasing the device ("Erase All Content and Settings") removes it.

## Assumptions

- iOS and the Secure Enclave work as documented; the OS is not compromised at capture time.
- The user moves the private key to the desktop securely (in practice it is generated there and never leaves).
- The QR code scan happens in a trusted setting (the user's own screen, not observed by a key substitution attacker who can swap the code).

## Residual risks we mitigate but cannot eliminate

| Risk | Mitigation |
| --- | --- |
| App-switcher snapshot captures the UI | Cover the whole scene, sheets and alerts included, with a separate top-level window shown in `sceneWillResignActive`. Stop every camera session when the scene isn't active. Never show image content outside the live preview |
| Framework-internal caching of capture data | Use `AVCapturePhotoOutput` in-memory delivery only. Verify with filesystem diffing during testing |
| EXIF metadata identifies location or device | Never request location permission. CLI can strip metadata on decrypt |
| Ciphertext on device is evidence of activity | Optional delete-after-transfer. Files excluded from device backup |
| Swapped or added public key | Fingerprint shown on both sides. Adding or removing a key requires device-owner authentication (passcode, Face ID, or Touch ID), which stops someone handed the unlocked phone but not someone who knows or can compel the passcode. The camera screen shows the number of keys in use and, after any change, when the keys changed until dismissed (an option, on by default; turning it off requires device-owner authentication, and changes are still recorded while it's off). `ecam decrypt` counts the recipients in each file's authenticated header and warns, exiting non-zero, when a file is encrypted to more keys than expected (`--recipients`, default 1); this catches an added key whoever added it. A key *replaced* rather than added shows up as files that don't decrypt |
