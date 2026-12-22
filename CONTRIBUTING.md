# Contributing to aussuacha

[Open an issue](https://github.com/andi-0309/aussuacha/issues/new/choose) with a brief description of your workflow, your app and macOS versions, and the shortest steps that reproduce the problem. Issues and pull requests are public. Use synthetic examples and remove private metadata. Write documentation and user-facing text in English.

## Finding your way around

The Swift sources are in `Sources/aussuacha/`.

- `AussuachaApp.swift` defines the entry point and keyboard shortcuts. `Session.swift` and `Actions.swift` coordinate review, selection, and undo.
- `Viewer.swift`, `Workspace.swift`, and `PhotoNotes.swift` connect the active photo to the rating bar. During rapid navigation, every measurement must belong to the photo on screen.
- `Imaging.swift`, `FaceDetection.swift`, and `EyeSharpness.swift` measure image features locally. `Learning.swift` and `AutomaticLearning.swift` handle personalized suggestions.
- Route all sidecar changes through `XMPStore`. Treat original images as read-only and use temporary copies for testing.

## Before opening a pull request

Keep each pull request focused on one change. Add a regression test for bug fixes. The app entry point registers the built-in tests under `--self-test`.

```sh
./build.sh test
./build.sh
```

For interface changes, check narrow and wide windows, keyboard navigation, and light and dark mode. Include the checks you ran and any limitations in your pull request.

## Releases

Match the version in `Tools/Info.plist` to a release note in `docs/releases/<version>.md`. Pushing a tag such as `v1.7.3` starts the release workflow. It checks the version and notes, runs the tests, builds the app, and publishes the disk image and SHA-256 checksum. Keep local settings, photos, and personal models out of release artifacts.
