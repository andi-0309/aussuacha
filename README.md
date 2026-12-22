![aussuacha – Photo culling for macOS](docs/assets/aussuacha.svg)

<div align="center">

**[Download for macOS ↓](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg)**   ·   [Release notes](https://github.com/andi-0309/aussuacha/releases/latest)   ·   [User guide](docs/Guide.md)   ·   [Keyboard shortcuts](docs/Guide.md#keyboard-shortcuts)

[![macOS](https://img.shields.io/badge/macOS-14%2B-185DA9?logo=apple&logoColor=white)](#installation)
[![Apple silicon](https://img.shields.io/badge/Apple_Silicon-arm64-185DA9)](#installation)
[![Latest release](https://img.shields.io/github/v/release/andi-0309/aussuacha?label=Release&color=185DA9)](https://github.com/andi-0309/aussuacha/releases/latest)
[![macOS tests](https://github.com/andi-0309/aussuacha/actions/workflows/macos.yml/badge.svg?branch=main)](https://github.com/andi-0309/aussuacha/actions/workflows/macos.yml)

</div>

## Which shot would you keep?

**aussuacha** groups similar photos and suggests up to two picks per group. Compare expressions, check eye sharpness at 100%, and rate each frame from the keyboard. Analysis runs on your Mac, even offline. No account required.

[![aussuacha showing a wedding shoot, a vertical filmstrip, two face close-ups, and the rating bar](docs/assets/review.jpg)](docs/assets/review.jpg)

*App screenshot with AI-generated sample photos and fictional camera settings.* [View in light mode](docs/assets/review-light.jpg)

## Your first pass

1. **Open a folder** with <kbd>⌘</kbd> <kbd>O</kbd>. aussuacha includes subfolders and skips Lightroom previews.
2. **Compare frames** with <kbd>B</kbd>. Jump to the suggested favorite in a group and back. Hold <kbd>Space</kbd> to check focus.
3. **Rate the photo** with <kbd>Return</kbd> to accept the suggestion or <kbd>0</kbd> through <kbd>5</kbd> to set your own rating. Use <kbd>↑</kbd> and <kbd>↓</kbd> to browse without rating.

| What to look for | How it works |
| --- | --- |
| **Faces** | The number on each face scores eye openness and expression. The arc shows sharpness. With no faces in view, you can pan a 100% crop. |
| **Exposure** | Auto exposure helps you compare shots under changing light. Hold <kbd>V</kbd> for the unadjusted preview. Press <kbd>J</kbd> to check highlights. The noise estimate comes from full-resolution pixels. |
| **Filmstrip** | Gold stars show your saved rating. A green check suggests one star. Numbers from 0 to 9 rank alternatives, with 9 closest to a pick. |
| **Personal Selection** | The app learns locally from your choices after a review. It uses no fixed quota and gives no preference to the first shot in a group. |

**Your original photos stay intact.** aussuacha saves ratings, color labels, and capture time corrections to XMP sidecars. Return can replace an existing rating. Try the [Lightroom Classic and Bridge workflow](docs/Guide.md#xmp-and-adobe) on copies first, especially for JPEG and DNG.

## Installation

You'll need a Mac with **Apple silicon** running **macOS 14 or later**. The app is in English and follows your system's light or dark appearance.

1. Download and open [aussuacha.dmg](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg).
2. Quit any earlier version. Drag **aussuacha.app** to **Applications** and eject the disk image.
3. Open **aussuacha** from Applications. Upgrades keep your settings, preview cache, and personal model.

> [!IMPORTANT]
> The app is ad hoc signed and has not been notarized by Apple. macOS may block the first launch. Verify the source and review [Apple's guidance on opening apps](https://support.apple.com/en-us/102445).

<details>
<summary>Verify the download with SHA-256</summary>

Save the [checksum](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg.sha256) from the same release alongside the disk image. If both files are in Downloads, run these commands in Terminal.

```sh
cd ~/Downloads
shasum -a 256 -c aussuacha.dmg.sha256
```

`aussuacha.dmg: OK` confirms that the download matches the published checksum.

</details>

## Build from source

The Swift package uses SwiftUI, AppKit, Vision, Core Image, and Image I/O. It has no third-party dependencies. Install the Xcode Command Line Tools with Swift 6 and the macOS SDK on an Apple silicon Mac.

```sh
git clone https://github.com/andi-0309/aussuacha.git
cd aussuacha
./build.sh test
./build.sh
open .build/aussuacha.app
```

Run `./Tools/dmg.sh` to package the app and guide and generate the checksum. The [macOS workflow](.github/workflows/macos.yml) checks changes and publishes tagged releases after testing.

## Testing and limitations

The self-tests use temporary files to check XMP conflicts, undo, local learning, subfolder scans, preloading, exposure, noise, and the link between measurements and the photo on screen. For 1.7.3, the rating bar was also checked in light and dark mode at window widths starting at 1,000 points.

Full-resolution RAW support depends on your camera and macOS version. Reflections, motion blur, and small faces can affect the measurements. Check close-ups before deciding which frames to keep.

[Report a bug or suggest a feature](https://github.com/andi-0309/aussuacha/issues/new/choose) · [Contributing](CONTRIBUTING.md) · [Privacy](docs/Guide.md#privacy)
