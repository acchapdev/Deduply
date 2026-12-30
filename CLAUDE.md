# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

macOS SwiftUI app that finds duplicate images across folders and mounted volumes, lets the user pick a keeper per group, and copies the result into a date-organized destination. Pure SwiftPM: no Xcode project, no third-party dependencies.

## Commands

```sh
swift build                    # debug build
just app                       # dist/Deduply.app; `just install` copies it to /Applications
swift build -c release
swift run Deduply              # launches the GUI
swift test                     # needs Xcode; Command Line Tools alone lack XCTest
swift test --filter OrganizerTests                  # one class
swift test --filter GroupingTests/testFolderLayouts # one test
```

The app bundle is assembled by the `justfile` from the SwiftPM release build plus `Packaging/`. It has its own bundle ID, so its user defaults (the remembered destination) are separate from those of `swift run`. The library index is shared.

The app was called "Image Organizer" until it was renamed. `Organizer.loadIndex` copies an index from the old `ImageOrganizer` support folder if there is no new one yet.

There is no linter config. Tests must pass a temporary `indexURL` to `Organizer` so they never touch the real library index, and can await the task returned by `scan` or `organize`.

The README pipes output through `tee` into `logs/`. Use `set -o pipefail` when doing that, or a failed build looks successful. `logs/` is not gitignored.

## Core invariant

**Copy-only: source files are never moved, modified or deleted.** The UI text and README promise this. "Culled" only means excluded from the copy.

## Architecture

`ContentView` owns everything: two `@MainActor` `ObservableObject`s (`Scanner`, `Organizer`) and one `ScanSettings` value, which is passed into each operation. Scanner and Organizer do not know about each other; `ContentView` hands `scanner.records` and `scanner.groups` to `organizer.organize`.

1. **`Scanner.scan`** starts a task that calls `Scanner.analyze`, which is `nonisolated async` so the walk, EXIF reads, hashing and grouping all run off the main actor and are cancelled with the task. It reports progress back through a `@MainActor` closure. A destination inside a scanned folder is skipped, and each file is recorded once even if folders overlap.
2. **`Scanner.group`** unions exact matches (SHA-256) and near matches (dHash Hamming distance ≤ `perceptualThreshold`) in a single union-find. Near matches are therefore transitive: two members of a group can be further apart than the threshold. `NearMatches` avoids comparing every pair by only comparing hashes that share a band of bits, for thresholds up to 12; its test checks it against the all-pairs result. Flat images have no dHash (`hasPerceptualHash` is false), so they only match exactly.
3. **The Duplicates tab** writes `keeperID` directly into `scanner.groups`. `DuplicateGroup.keeper` falls back to the first member, so `members` order (largest, then path) is the default choice.
4. **`Organizer.organize`** copies all records except culled ones into `destination/<layout folder>/`, dated by `ImageRecord.bestDate` (EXIF, else modification date). An identical file already there (size and SHA-256) is skipped; a different one gets a ` (2)` name. Afterwards, including after a cancel or failure, entries are merged by path into two indexes: the library index (all destinations) and `index.json` in the destination (its own files only). An existing index that can't be decoded is reported and never overwritten.
5. **The Library tab** reads `organizer.library`, loaded at launch from `~/Library/Application Support/Deduply/index.json`.

Scan results and most settings live only in memory. The index files and the last destination (`destinationPath` in user defaults) are the only persisted state. `organize` refuses to run if the destination folder is missing, so an unmounted drive is never recreated as a local folder. Copies go to a hidden `.partial` file first and are then renamed.

Use `.buttonStyle(.action)` for main actions, not `.borderedProminent`, which follows the system accent and looks disabled with Graphite.

Both `cancel()` methods only request cancellation; the running task clears `isScanning`/`isCopying` itself, and a new run is refused until then.

`PLAN.md` holds the ordered plan of remaining work and tracks what is done.
