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
2. **Hold <kbd>C</kbd>** for a read-only comparison with a strong alternative. Release to return. Hold <kbd>Space</kbd> to check focus.
3. **Rate the photo** with <kbd>Return</kbd> to accept the suggestion or <kbd>0</kbd> through <kbd>5</kbd> to set your own rating. Use <kbd>↑</kbd> and <kbd>↓</kbd> to browse without rating.
4. **Review your picks** with <kbd>Q</kbd>. Look for missed series, similar selections, sharper alternatives, possible blinks, and technical issues. Press <kbd>Q</kbd> again to go back.

| What to look for | How it works |
| --- | --- |
| **Photo only** | Press <kbd>H</kbd> to hide the panels and ratings. Press it again to restore the workspace. |
| **Faces** | The number on each face scores eye openness and expression. The arc shows sharpness. With no faces in view, you can pan a 100% crop. |
| **Exposure** | Auto exposure meters faces or the main subject. A warning appears at ±2.0 EV. Hold <kbd>V</kbd> for the unadjusted preview. Press <kbd>J</kbd> to see which RAW highlights may be hard to recover. Noise is measured after correction at full resolution. |
| **Filmstrip** | Gold stars show your saved rating. A green check suggests one star. Numbers from 0 to 9 rank alternatives, with 9 closest to a pick. Press <kbd>S</kbd> to collapse other series. |
| **Filters** | Click **1 ★** and **2 ★** to see either rating. Select multiple colors the same way, then narrow the results by camera. Click any active filter to remove it. |
| **Review views** | Hover beside the folder to see what the active view includes. Click for a [list of views](docs/assets/review-views.png) with one-line descriptions and a checkmark beside the current choice. [How the views work](docs/Guide.md#review-views) |
| **Personal Selection** | The app learns locally how expression, focus, and framing interact in the photos you choose. It uses no fixed quota and gives no preference to the first shot in a group. |

**Your original photos stay intact.** aussuacha saves ratings, color labels, and capture time corrections to XMP sidecars. Return can replace an existing rating. Try the [Lightroom Classic and Bridge workflow](docs/Guide.md#xmp-and-adobe) on copies first, especially for JPEG and DNG.

## Shared galleries

Open the same top-level folder on each Mac. You’ll see an **aussuacha** folder in Finder. Its `gallery.sqlite` database covers the whole shoot, including subfolders. On the next visit it checks for changes and reuses existing analysis. Hover over the photo count to see how many photos were restored.

Everyone shares one rating and color label per photo through XMP. Press **⌘R** to bring in edits from another reviewer. Your viewing history and personal model stay on your Mac. [Read about permissions, conflicts, and synced folders](docs/Guide.md#shared-galleries).

## Installation

You'll need a Mac with **Apple silicon** running **macOS 14 or later**. The app is in English and follows your system's light or dark appearance.

1. Download and open [aussuacha.dmg](https://github.com/andi-0309/aussuacha/releases/latest/download/aussuacha.dmg).
2. Quit any earlier version. Drag **aussuacha.app** to **Applications** and eject the disk image.
3. Open **aussuacha** from Applications. Upgrades keep your settings, preview cache, and personal model.

**Already on 1.8.0 or later?** The app checks GitHub daily and installs signed updates when you quit. Choose **aussuacha → Check for Updates…** to check immediately. [Update preferences](docs/Guide.md#app-updates) include notification-only and manual modes. Versions through 1.7.3 need one manual upgrade.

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

The Swift package uses SwiftUI, AppKit, Vision, Core Image, and Image I/O. Swift Package Manager downloads the pinned [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) framework for software updates. The app includes its license. Install the Xcode Command Line Tools with Swift 6 and the macOS SDK on an Apple silicon Mac.

```sh
git clone https://github.com/andi-0309/aussuacha.git
cd aussuacha
./build.sh test
./build.sh
open .build/aussuacha.app
```

Run `./Tools/dmg.sh` to package the app and guide and generate the checksum. The [macOS workflow](.github/workflows/macos.yml) checks changes and publishes tagged releases after testing.

## Testing and limitations

For 1.10.1 we tested the move from a hidden project folder to a visible one. The database contents and modification time stayed unchanged. Tests also cover an existing destination, symbolic links, unrelated files and damaged databases.

For 1.10.0, reopening 1,085 synthetic JPEGs with XMP in 18 local subfolders took **0.36 s** until all suggestions were ready, down from 1.17 s in 1.9.1. The first selection was available in 66 ms. These are medians of five warm runs with existing analysis, excluding app launch and drawing. After one external edit, the index restored 1,084 unchanged entries. Network performance depends on the server.

Temporary galleries covered folder moves, duplicate names, interrupted reads, damaged indexes, access permissions and XMP changes. Two independent sessions on one Mac tested concurrent edits to different photos, stale edits to the same photo and undo. We have not tested concurrent use across two Macs on a NAS.

In 1.9.1 the single red overlay estimates highlight risk from a separate −2 EV RAW rendering. An independent local comparison with sensor samples from 12 Nikon NEFs found broad saturation in two frames. The overlay flagged those two and stayed clear on the other ten. This small check covers one workflow. The app uses the macOS RAW decoder, and other cameras and editing software may recover different amounts of detail.

Tests cover bright fabric with texture, single-channel saturation, isolated glints, missing RAW results, overlay alignment, changes to auto exposure, and old cached previews. We also checked native macOS menu states, view descriptions, and filtered views with synthetic photos in light and dark windows.

For 1.9.0 we tested review presets, filtered series covers, comparison without accidental edits, face alignment, quality thresholds, and cancellation of background checks. A separate local run rendered synthetic photos in light and dark windows from 1,000 to 1,570 points wide. It checked the return from a comparison and quality check, hidden panels, and fading face ratings. We also verified that local training decisions survive an upgrade and that reversing frame order preserves the recommendations.

Face crops follow position and size, so people crossing paths can swap places. Quality warnings are prompts to look again. A smile, intentional motion blur, or an unusual composition can change what makes a frame worth keeping.

The filter tests combine one- and two-star ratings with red and blue labels and a camera filter. They cover deselection, empty results, reset, undo, and keyboard navigation in both rating sort directions. Separate tests check custom labels, equivalent Adobe label names, and photos without a label. Counts always refer to the full folder.

The self-tests use temporary files to check XMP conflicts, undo, local learning, subfolder scans, preloading, exposure, noise, and the link between measurements and the photo on screen. For 1.8.0 we checked backlit portraits, the ±2.0 EV boundary, cache changes after subject detection, and the noise estimate against corrected pixels. The rating bar was checked in light and dark modes at window widths starting at 1,000 points. A local integration test installed a signed update on quit in an isolated app bundle. The publisher verification tool rejected modified feeds and packages.

Full-resolution RAW support depends on your camera and macOS version. Reflections, motion blur, and small faces can affect the measurements. Check close-ups before deciding which frames to keep.

[Report a bug or suggest a feature](https://github.com/andi-0309/aussuacha/issues/new/choose) · [Contributing](CONTRIBUTING.md) · [Privacy](docs/Guide.md#privacy)
