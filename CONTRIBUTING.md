# Contributing to aussuacha

[Open an issue](https://github.com/andi-0309/aussuacha/issues/new/choose) with a brief description of your workflow, your app and macOS versions, and the shortest steps that reproduce the problem. Issues and pull requests are public. Use synthetic examples and remove private metadata. Write documentation and user-facing text in English.

## Finding your way around

The Swift sources are in `Sources/aussuacha/`.

- `AussuachaApp.swift` defines the entry point and keyboard shortcuts. `Session.swift` and `Actions.swift` coordinate review, selection, and undo.
- `Viewer.swift`, `Workspace.swift`, and `PhotoNotes.swift` connect the active photo to the rating bar. During rapid navigation, every measurement must belong to the photo on screen.
- `Imaging.swift`, `FaceDetection.swift`, and `EyeSharpness.swift` measure image features locally. `Learning.swift` and `AutomaticLearning.swift` handle personalized suggestions.
- `GalleryDatabase.swift` stores the shared folder index. `GalleryIndex.swift` batches updates and `Changes.swift` checks for edits from other reviewers. Resolve paths from a fresh directory listing and keep XMP authoritative.
- Route all sidecar changes through `XMPStore`. Treat original images as read-only and use temporary copies for testing.

## Before opening a pull request

Keep each pull request focused on one change. Add a regression test for bug fixes. The app entry point registers the built-in tests under `--self-test`.

```sh
./build.sh test
./build.sh
```

For interface changes, check narrow and wide windows, keyboard navigation, and light and dark mode. Include the checks you ran and any limitations in your pull request.

## Releases

1. Increment both the marketing version and the integer build number in `Tools/Info.plist`. Add notes in `docs/releases/<version>.md`. Run the tests, build, and run `./Tools/dmg.sh`.
2. On the signing Mac, run `./Tools/publish-update.sh --preview` to validate a local disk image. The test feed stays in `.build/publisher`.
3. Push the reviewed commit and its annotated tag (for example `v1.8.0`). GitHub Actions rebuilds and tests the app, then publishes the disk image and SHA-256 checksum. Confirm the actions succeeded on the expected commit.
4. With a clean checkout at the tagged commit, run `./Tools/publish-update.sh` on the signing Mac. It downloads the public versioned asset, checks the checksum, bundle signature, metadata, guide and Sparkle framework, then signs the image and feed. Review and push the resulting `appcast.xml` to `main`. Only this last step offers the release to installed apps.

The publishing tool uses a dedicated Ed25519 key in the macOS login Keychain. It supplies it to the pinned Sparkle signer through a pipe. Never commit signing material or share it with GitHub Actions. Keep an encrypted backup of the signing key. Losing it requires a manual upgrade for existing installations. The app contains only the public verification key.

For an independent fork, use your own bundle ID, repository URLs and Keychain service name. Compile `Tools/SignRelease.swift` into `.build/publisher/sign-release` and run it with `--setup` once to create a key and print its public part for `SUPublicEDKey`. When upgrading Sparkle, verify both the archive checksum in `Package.swift` and the signing tool checksum in `Tools/SignRelease.swift`.
