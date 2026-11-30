# Security Policy

ECam exists to protect people who may be at real risk, so security reports are taken seriously and are very welcome.

## Reporting a vulnerability

**Please report vulnerabilities privately through GitHub:**

1. Go to the [Security tab](https://github.com/adcaudill/encryptingcamera/security) of this repository.
2. Click **Report a vulnerability**.

Or go directly to [the private reporting form](https://github.com/adcaudill/encryptingcamera/security/advisories/new).

Only the maintainers can see the report. **Please don't open a public issue, pull request, or discussion about a vulnerability** until it has been fixed and disclosed.

### What to include

- What the problem is, and which part it affects (iOS app, encryption library, `ecam` desktop tool, or the design).
- How to reproduce it: steps, inputs, or a proof of concept.
- What an attacker could achieve, and under what conditions. For example: physical access to an unlocked phone, a forensic image, or access to the computer.
- The version or commit you tested.

**Don't include real photos or personal information.** If a reproduction needs an image, use a test image.

## What's in scope

Anything that undermines the protections described in [`design/THREAT_MODEL.md`](design/THREAT_MODEL.md), including:

- Unencrypted image data, or anything derived from it, being written to the phone's storage (files, caches, thumbnails, app-switcher snapshots, logs, backups).
- Weaknesses in how photos are encrypted, or files that don't follow the [age](https://age-encryption.org/v1) format.
- Ways to make the app encrypt to an attacker's key without the user noticing, or to get a key accepted that doesn't match what the user verified.
- Problems in `ecam`: key storage, decryption, metadata stripping that leaves identifying data behind, or overwriting files.
- Flaws in the design itself.

Limitations already listed under "What ECam protects against, and what it doesn't" in the [README](README.md#what-ecam-protects-against-and-what-it-doesnt) aren't vulnerabilities in themselves. If you find one of them is worse than described, please report that.

Vulnerabilities in [age](https://github.com/FiloSottile/age), Go, Swift, or iOS should be reported to those projects. If one affects ECam, a heads-up here is appreciated.

## Supported versions

ECam is in early development and has no releases yet. Security fixes go to the `main` branch.

## Disclosure

You'll get an acknowledgement as soon as possible, and we'll work with you on a fix and a disclosure timeline. Credit is given in the advisory unless you'd prefer to remain anonymous.
