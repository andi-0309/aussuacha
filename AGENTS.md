# aussuacha

Work in the Swift package. Photo review runs offline on Apple silicon with macOS 14 or later. Use English throughout the app and repository. Preserve keyboard navigation and ensure that each rating applies to the photo the user can see.

* Treat photos as read-only inputs. Limit writes in photo folders to unambiguously matched XMP sidecars through `XMPStore` and the rebuildable `aussuacha/gallery.sqlite` index and its journal through `GalleryDatabase`. Only move a dedicated legacy `.aussuacha` folder after validating its database. Keep personal training data out of the index. Keep analysis offline. Network access is reserved for software updates. Keep the release signing key on the signing Mac. Keep private images out of logs and the repository. Use synthetic examples for screenshots.
* Treat camera timestamps as local wall time without daylight saving conversions. Always calculate offsets from the original EXIF timestamp.
* Browsing must never write stars. Learn automatically from actual choices near the end of a review. Exclude unconfirmed suggestions, unseen images, and explicitly skipped photos from training. Keep the learning store separate from the cache.
* Run `./build.sh test` and `./build.sh` before release. Integration tests must create temporary files. Never alter existing shoots or Adobe catalogs for testing.
* Commit each change separately. Document limitations and the tests actually run in `README.md`.
