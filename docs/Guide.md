# aussuacha · User guide

[Project page](https://github.com/andi-0309/aussuacha) · [Keyboard shortcuts](#keyboard-shortcuts) · [Shared galleries](#shared-galleries) · [Checking image quality](#checking-image-quality) · [XMP and Adobe](#xmp-and-adobe) · [Privacy](#privacy)

## Your first pass

1. Press **⌘O** to open a photo folder. The app scans subfolders and displays suggestions as analysis progresses.
2. Check the bar below the photo. **Image quality** is on the far left. **Color labels, your star rating, and the AI suggestion** are in the center. **Camera settings** are on the right.
3. Press **Return** to accept the suggestion or **0–5** to set your own rating. Use **↑** and **↓** to browse without rating.
4. Click **1 ★** and then **2 ★** in the top toolbar to see photos with either rating. Click a selected value again to remove just that filter.

The app saves ratings and color labels to sidecar files as you go. Once the last save finishes, you can quit without a separate review or export step.

> [!IMPORTANT]
> **Return can replace an existing rating, even with zero stars.** Use **⌘Z** to undo the last change. Try your editing workflow on a small folder of copies first.

### Reading suggestions

Gold stars in the filmstrip show your saved rating. The colored badge below the thumbnail shows the AI suggestion.

| Badge | Meaning | Rating saved with Return |
|---|---|---|
| Green check ✓ | Suggested pick | 1 star |
| Light green 7–9 | Strong alternative, with 9 closest to a pick | 0 stars |
| Yellow 3–6 | Other alternative | 0 stars |
| Red 0–2 | Significant quality concerns | 0 stars |
| Gray dots … | Analysis in progress | No change |

The scores help you compare similar shots within a series. They do not represent probabilities. When enough detail is available, the second half of the badge summarizes the [face scores](#eyes-expression-and-sharpness).

The AI considers subject sharpness, exposure, expression, and composition. It can suggest up to two picks per series or none if the whole series is weak. There is no fixed quota. The app ignores frame order when ranking photos and learning from your decisions. Suggestions can change as analysis finishes. Your saved stars stay in place.

### Rating and moving on

By default, the current photo stays on screen after you rate it. Turn on **Review → Auto-advance after rating** to move on after Return, the star keys, or X. If a rating puts a photo outside the current filter, the photo stays visible until you move on. The app ignores additional rating keys while saving.

For an unrated photo, **X** rejects the displayed suggestion locally without setting an Adobe reject flag. **K** moves on and excludes the unrated photo from learning. To save a zero-star rating, press **0**.

## Review views

Hover over the button beside the folder to see what the current view includes. Click it for a short explanation of each view. Use the arrow keys and Return to choose one, or Escape to close the list. You can also use **Review → Review views**.

Choosing a preset resets the star, color, and camera filters across the folder and keeps your sort order. A checkmark follows the active view, even when you narrow a selection with another camera or color. If your filters no longer match a preset, the button shows **Custom filters**.

| View | What you see |
|---|---|
| First pass | All photos |
| Refine selection | Photos with 1, 2, or 3 stars |
| Black and white | Photos with 2 stars |
| Highlights | Photos with 3 stars |
| Series without a pick | Readable candidates from multi-photo series with no saved stars |
| Quality check | One candidate per missed series and selected photos that may deserve another look |

**Hold C** to preview a strong alternative in the same series. Release it to restore your original photo and framing. The app keeps the active thumbnail in place and shows the alternative’s name below the photo. The comparison is read-only and leaves the alternative’s viewing history unchanged. **B** takes you to the favorite if you want to rate it.

The face tiles follow the closest matches in position and size. If there is no match, an approximate crop appears without a score. People changing places can confuse the alignment.

**Press Q** for an optional final check. The status bar shows why the photo appears. For similar picks or a sharper alternative, hold **C** to compare the pair. A camera, color, or star filter can hide the other image. To focus on one concern, open **Check by issue** in the review views menu.

- **Similar picks** looks for selected photos in one series with very similar composition and comparable facial expressions.
- **Sharper alternatives** looks for a similar unselected frame with a substantial focus advantage.
- **Possible blinks** checks visible closed eyes on prominent faces. A missing eye alone does not trigger a warning.
- **Technical warnings** covers soft focus, corrections of at least ±2 EV, measured noise of σ 5 or more, and large areas at risk of losing highlight detail. The final check flags at least 1% of the frame at risk in a RAW file or at least 0.5% saturated in other formats.

The app checks full-resolution measurements in the background. The status bar reports progress and any incomplete measurements. Leaving the check stops pending work. Press **Q** again to restore your filters and, when available, the photo you started from. The check never assigns or removes stars.

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘O · ⌘R | Open a folder · rescan |
| ↑ ↓ · ← → | Browse photos · switch series or move between crops when zoomed in |
| ⌘↑ ⌘↓ | Browse within the current series |
| Hold C | Compare with an alternative in the same series, then release to return |
| S | Collapse other series or expand all |
| Q | Check the selection or return to your previous view |
| H | Show only the photo or restore the panels |
| B | Jump to the visible series favorite and back |
| Return or Enter | Accept the displayed AI suggestion |
| 0 · 1 · 2 · 3 | No pick · keep · black-and-white edit · highlight |
| 4 · 5 | Assign four or five stars |
| X · K | Reject the suggestion · skip |
| 6 · 7 · 8 · 9 · P | Red · yellow · green · blue · purple |
| ⌘0 or the same color key again | Remove the color label |
| Space · Z | Zoom in on the subject · zoom in at the center. Hold Space for a quick look |
| + · − · E | Zoom in · zoom out · fit to window |
| F · Y | Toggle full screen · toggle the filmstrip |
| . · ⌘. | Toggle close-ups · toggle the movable crop |
| ⌥+ · ⌥− | Widen · narrow the close-up panel |
| A · J | Toggle auto exposure · toggle highlight warnings |
| Hold V | Compare without exposure correction or the highlight overlay |
| T · ⌘click · ⇧click · ⇧⌘click | Toggle a mark · add or remove a photo · mark a range · mark a series |
| ⌘A | Mark all visible photos |
| U | Sync a camera clock using a reference photo |
| ⌘Z · ⇧⌘Z | Undo · redo |
| ⌘, | Open Personal Selection and Settings |

Two and three stars help you plan edits and delivery. You still choose how to process and share those photos.

## Folders and series

**Formats.** The app looks for NEF, RAF, CR2, CR3, ARW, DNG, JPEG, HEIC, and TIFF files. Full-resolution RAW decoding depends on your camera model and macOS version. The scan skips hidden files, symbolic links to photos, macOS packages, and Lightroom catalogs, previews, and Smart Previews.

**New photos.** Choose **Rescan** from the folder menu or press **⌘R**. If photos are missing, check the filters and read permissions for subfolders. Star and color counts cover the entire scanned folder. The zero-star filter includes unrated photos. An external reject rating of −1 is separate.

**Filters.** Click any combination of star ratings and color labels in the top toolbar. No modifier key is needed. With **1 ★** and **2 ★** selected, adding **Red** and **Blue** shows red or blue photos with either one or two stars. Choose a camera to narrow the results further. You can include unlabelled photos and custom XMP labels too. Clearing the last value in a group removes that restriction. Filtering leaves saved ratings and labels unchanged.

**Sorting.** Sort by capture time, file name, camera, rating, color, AI pick, or series favorite. The curved arrow beside the sort controls resets the filters and sort order.

**Filmstrip.** A blue outline marks the active photo. A line connects photos in a series, and extra space separates groups. Drag the filmstrip’s right edge to resize thumbnails. Double-click to restore the default width. Right-click a photo to remove it from a series. Use the **…** menu to group marked photos, ungroup a series, or restore automatic groups.

**Series covers.** Press **S** to show one cover and a count for each other series. The cover favors your highest saved rating. Click it to open the series. You can also fold a single series from its right-click menu. The arrow keys still follow the full filtered order. In series with four or more visible photos, overlapping squares mark up to three strong candidates for comparison.

**Batch ratings.** Under **… → Apply AI suggestions**, choose the current series, marked photos, or visible photos. Review the list before saving. A series or marked set can include photos hidden by filters. The app skips existing stars, locally confirmed zero ratings, rejections, photos with errors, and photos awaiting a suggestion. An imported zero rating remains eligible until you confirm it locally.

### Shared galleries

1. **Open the same folder on each Mac.** The app creates a visible **aussuacha** folder inside the folder you opened. Its `gallery.sqlite` database covers photos in all supported subfolders. Opening a subfolder directly starts a separate index for that subfolder.
2. **Share the photos and their XMP files.** Each photo has one shared star rating, color label and capture time correction. Divide the shoot by camera or series if you work at the same time. Each Mac keeps its own viewing history, manual groups, undo history and personal model. Suggestions can differ between reviewers.
3. **Press ⌘R to refresh.** While you work, the app checks for changes about every 20 seconds and offers **Reload changes**. If another reviewer has edited a sidecar since you opened it, the app checks for a conflict before saving. Reload and review their change before trying again.

**Storage.** Everyone needs access to the project folder, the **aussuacha** folder and the sidecars. Concurrent work requires shared storage with reliable file locking and atomic file replacement. With cloud-synced copies, take turns and wait for sync to finish before switching Macs. A sync service can create conflicting copies. If the index is unavailable, the app can still use its local cache. Read-only folders allow viewing. Saving ratings requires write access.

**Reopening.** The app checks relative file names, photo sizes, modification times and sidecar changes. It reuses measurements for unchanged photos and processes new or changed files. Hover over the photo count for the number restored. A replacement photo with the same size and modification time can escape detection. Choose **Settings → Clear cache** with the gallery open to rebuild its analysis.

**Upgrading from 1.10.0.** The app renames the old hidden `.aussuacha` folder when it contains only the project index and the visible folder is available. If both folders exist, the visible one takes priority. The app leaves unrelated files in place.

**Moving a gallery.** Copy the entire project folder, including the **aussuacha** folder and XMP files. The index can be rebuilt from the photos and sidecars. Always keep the sidecars with your originals.

### Syncing camera clocks

If you photographed the same reference clock with each camera, you can correct the order of shots from different cameras.

1. Open the clock photo from the first camera and press **U**.
2. Enter the time shown in the photo as six digits, such as `143215` for 14:32:15. Check the date in `YYYY-MM-DD` format, especially for shots near midnight.
3. Verify the camera, photo count, and time offset. If several cameras share a model name and lack serial numbers, mark the relevant shots before opening the dialog and choose **Marked only**.
4. Save the correction to XMP. Repeat for the next camera.

Each correction starts from the original EXIF timestamp and uses local camera time without adjusting for daylight saving time. Photos without an EXIF timestamp are excluded. **⌘Z** undoes a camera correction in one step.

## Checking image quality

The bottom bar shows the measurements for the current photo. Read sharpness, expression, exposure correction, noise, and highlight warnings on the left. The camera, shutter speed, aperture, ISO, and focal length appear on the right. The app follows the light or dark appearance of macOS.

Press **H** for an unobstructed view. **H** or **Escape** restores the panels. The pointer hides after repeated keyboard navigation and returns when you move it. Face ratings fade after a short pause. Move the pointer across the image to reveal them or disable fading in **Settings**. Use **… → Photo display** for face boxes, exposure, and highlight controls. **Face close-ups** and **Pan view** follow the visible panel as you move between photos.

### Eyes, expression, and sharpness

Press **period (.)** to open the right panel. It shows face close-ups when the app detects faces and a movable 100% crop otherwise. Press **⌘.** to open the movable crop directly. The panel adapts to the number and size of detected faces. Drag its edge to set a width and double-click to return to automatic sizing. Tiny faces include extra surroundings to limit enlargement. Click a face tile to inspect that area. Drag the crop or use the navigator to pan. At 100%, one image pixel corresponds to one display pixel.

| Face marker | Green | Yellow | Red |
|---|---|---|---|
| Number for eye openness and expression | 7–9 | 3–6 | 0–2 |
| Arc for sharpness, especially around the eyes | 5–9 | 3–4 | 0–2 |

Hover over a face to read both scores. A smile can earn a high expression score even if the eyes are out of focus. Sharpness still affects the star suggestion. Gray indicates a missing measurement.

In a profile shot, one clearly visible eye is enough. An obscured eye carries no penalty. The face icon in the filmstrip reflects the average across measurable faces. A blink can get lost in a group average. Check individual markers, especially with reflections on glasses, small faces, or heads turned away from the camera.

### Exposure, highlights, and noise

- **A** toggles auto exposure. The app meters the inner area of each detected face and gives more weight to larger faces. With no faces, it meters the main object, then falls back to the frame if there is no clear subject. The correction is limited to ±3.0 EV. Hover over the EV value to see which area was used. Hold **V** to compare the unadjusted preview. Corrections leave the original photo and XMP development settings unchanged.
- **J** toggles a single red overlay. On RAW photos, red means highlight detail may be hard to recover. The app checks bright areas in a separate, reduced RAW rendering at −2 EV. It looks for broad, flat whites across all color channels and ignores isolated reflections. White fabric that still shows texture should usually stay clear. Changing auto exposure leaves this check unchanged.
- The sun icon shows the estimated area at risk. The RAW warning lights up at 0.3% of the frame. **J** can still reveal smaller patches. A dash means no estimate is available. The result depends on the macOS RAW decoder, so confirm important details in your editor. For other formats, red marks channel saturation in the original image.
- **Noise σ** estimates variation in smooth areas at full resolution after the preview correction. With auto exposure off, it measures the original rendering. The red overlay is excluded. The app shows the higher of the luminance and color noise estimates and flags values of 5 or more on a 0–255 scale. The estimate may be unavailable if too few smooth areas qualify. Separate alerts appear at ISO 3200 or above and for exposure corrections of at least 2.0 EV in either direction.

For supported RAW files, the main preview and face crops use the same rendering as the 100% view. The app preloads up to three nearby frames in each direction in the current filtered order. A preview may take a moment on first use, after a large jump, or after toggling A or J. Thumbnails and fallback previews may use the embedded camera JPEG. The preview does not apply Adobe profiles or XMP development settings.

## XMP and Adobe

aussuacha stores stars, color label text, and capture time corrections in XMP files alongside the photos. Original photos stay in place and unchanged. The app reads ratings and colors from sidecars and ignores ratings embedded in the image.

For RAW files, `.xmp` usually replaces the image extension. For JPEG, HEIC, and TIFF, the app appends `.xmp` to the full file name. It reuses existing sidecars when the match is unambiguous. Always copy or move sidecars along with the photos.

> [!WARNING]
> Back up your catalog and save pending edits before switching applications. Reading metadata from files can replace changes in a catalog. Avoid writing from multiple applications at once.

- **Lightroom Classic.** To start from the catalog’s current state, save metadata to files with **⌘S** before reviewing. Rescan in aussuacha with **⌘R**. After review, select the relevant photos in Lightroom Classic and choose **Metadata → Read Metadata from Files**.
- **Bridge.** Press **F5** to refresh if needed. After making changes in Bridge, press **⌘R** in aussuacha.
- **JPEG and DNG.** Sidecar exchange can be unreliable with these formats. Adobe applications may write metadata directly into the image file. Use copies if you need to keep originals untouched.
- **Color labels.** Match the exact label text across apps. Fresh installations use the English Bridge labels **Select**, **Second**, **Approved**, **Review**, and **To Do**. Press **⌘,** and edit **XMP color labels** to change the text for future labels. Existing label preferences and older XMP labels remain supported.

### If a save fails

The app blocks writes when a sidecar is ambiguous, invalid, or has changed externally. Back up the affected files and inspect them before rescanning with **⌘R** and repeating your decision. For temporary write failures, check permissions and available disk space, then retry.

You can undo up to 150 actions in the open folder. Switching folders, restarting, clearing the cache, or resetting the model ends the undo history. Rescanning also clears the history if files involved in earlier actions changed externally.

## App updates

Starting with 1.8.0, choose **aussuacha → Check for Updates…** to check immediately. Older versions require a one-time [manual installation](https://github.com/andi-0309/aussuacha#installation). In **Settings → GitHub updates**, choose how future releases are handled.

| Mode | Behavior |
|---|---|
| Install on quit (default) | Check daily, download new versions in the background, and install as you quit. macOS may ask for permission. |
| Notify me | Check daily and ask before downloading. |
| Manual | Check only when you use the app menu. |

Sparkle checks a signed feed hosted on GitHub and verifies the signed GitHub Release disk image before opening it. Like any download, checks connect to GitHub and expose your IP address and software version. System profiling is off. No photo data, file paths, ratings or training data are sent. You can continue reviewing offline.

## Privacy

Analysis and personal learning run locally on your Mac without an account. The app does not upload photos for analysis. Anyone with read access to the shared index can see photo names, camera metadata, analysis results including face locations, and cached XMP ratings and labels. The index contains no image previews. Cloud sync settings apply to both the index and sidecars.

**When does the app learn?** Once you have viewed at least 95% of the readable photos in the main window and analysis has finished, the model updates after a brief pause or when you leave the folder. Thumbnails and preloaded frames do not count as views. If you have made a selection, the model gives a little weight to viewed photos you left unpicked. It excludes unseen photos, errors, and shots skipped with K. Learning never assigns stars.

The model reuses existing local decisions to learn combinations such as narrowed eyes with a smile or a soft subject against a distinct background. A clear focus error on every face still limits a suggestion. The app cannot reliably tell whether a creative effect was intentional.

**What stays on the Mac?** Press **⌘,** for the learning report. Turning off **Personalized suggestions** shows general recommendations while the model continues to learn. Resetting the model clears local training decisions, rejections, and model measurements. The stars in your sidecars remain intact.

| Location | Contents |
|---|---|
| Alongside your photos | XMP sidecars with the saved edits |
| `aussuacha/gallery.sqlite` inside the opened folder | Shared, rebuildable photo index |
| `~/Library/Application Support/Lichtwahl` | Local decisions, learning data, series corrections, and a journal for recovering interrupted writes |
| `~/Library/Caches/de.lichtwahl.local/v2` | Image previews and analysis data |

The app retains these internal paths for compatibility with earlier versions. Clearing the cache in Settings frees space and preserves your learned preferences. The app rebuilds previews as needed.
