# Plan

All work happens on the `acc-claude` branch. Each phase is one or more small commits, and `swift build` (plus `swift test` from phase 2 on) must pass before each push.

## Phase 1: Fix the build (done)

`ContentView.swift` uses `ContentUnavailableView`, which needs macOS 14, but the package targeted macOS 13.

- [x] Raise the deployment target to `.macOS(.v14)` in `Package.swift`
- [x] Update the README requirement to macOS 14+

The alternative was a hand-written empty-state view to keep macOS 13 support. Raising the target is one line and also clears the `NSImage` `Sendable` warnings.

## Phase 2: Add tests (done)

There is no safety net for an app whose job is handling someone's photos.

- [x] Add an `DeduplyTests` target
- [x] Cover `Scanner.group` (exact, perceptual, both, transitive groups), `DateFolderLayout.folder(for:)`, and `ImageHasher` with images generated in the test
- [x] Cover `Organizer.organize` in a temporary folder, including that source files are unchanged. This needs the index location to be injectable so tests never touch the real one

## Phase 3: Fix organizing (done)

- [x] Re-running must not create ` (2)` copies. Before picking a new name, check the existing file and its numbered variants; skip when size and SHA-256 both match. Size alone could skip a different photo
- [x] Merge each run into the library index instead of replacing it, keyed by destination path. Record skipped files too
- [x] Refresh `index.json` in the destination on every run
- [x] Save the index for files already copied when a run is cancelled or fails
- [x] Report index write failures instead of ignoring them

## Phase 4: Fix scanning (done)

- [x] Move the folder walk and EXIF reads off the main actor so the window stays responsive on slow NAS shares
- [x] Make Cancel stop the hashing, and show progress while hashing
- [x] Fix the `makeIterator` warning, which becomes an error in Swift 6 mode
- [x] Flat images (blank or solid colour) all get dHash 0 and are grouped as near-duplicates. Treat them as having no perceptual hash
- [x] Skip the destination folder when it sits inside a scanned folder
- [x] Overlapping folders listed the same file twice, as a duplicate of itself

## Phase 5: Speed and polish (done)

- [x] Load downsampled thumbnails through ImageIO; full-size images are currently decoded for a 96×72 view
- [x] Hash several files at once, with a limit
- [x] Speed up perceptual grouping, which compares every pair
- [x] Remember the destination between launches. It is only skipped during a scan if it was chosen first
- [x] Copy to a temporary name, then rename, so an interrupted copy (such as a dropped NAS connection) can't leave a partial file under the final name
- [x] Library format filter: "JPG" misses `.jpeg`, and several supported formats are not listed
- [x] Main buttons looked disabled with the Graphite accent colour; they now have a fixed bright colour

## Phase 6: Double-clickable app (done)

- [x] `just app` and `just install`, with an icon, folder permission messages and local signing
- [x] Rename from "Image Organizer" to Deduply, copying the existing library index to the new location
