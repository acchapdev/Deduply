# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

macOS SwiftUI app that finds duplicate images across folders and mounted volumes, lets the user pick a keeper per group, and copies the result into a date-organized destination. Pure SwiftPM: no Xcode project, no third-party dependencies.

## Commands

```sh
swift build                    # debug build
swift build -c release
swift run "Image Organizer"    # launches the GUI; the product name has a space, the target is ImageOrganizer
swift test                     # needs Xcode; Command Line Tools alone lack XCTest
swift test --filter OrganizerTests                  # one class
swift test --filter GroupingTests/testFolderLayouts # one test
```

There is no linter config. Tests must pass a temporary `indexURL` to `Organizer` so they never touch the real library index, and can await the task returned by `organize`.

The README pipes output through `tee` into `logs/`. Use `set -o pipefail` when doing that, or a failed build looks successful. `logs/` is not gitignored.

## Core invariant

**Copy-only: source files are never moved, modified or deleted.** The UI text and README promise this. "Culled" only means excluded from the copy.

## Architecture

`ContentView` owns everything: two `@MainActor` `ObservableObject`s (`Scanner`, `Organizer`) and one `ScanSettings` value, which is passed into each operation. Scanner and Organizer do not know about each other; `ContentView` hands `scanner.records` and `scanner.groups` to `organizer.organize`.

1. **`Scanner.scan`** walks the roots and reads EXIF/size metadata on the main actor, then computes SHA-256 and dHash in one detached task, then calls the static `Scanner.group`.
2. **`Scanner.group`** unions exact matches (SHA-256) and near matches (dHash Hamming distance ≤ `perceptualThreshold`) in a single union-find. Near matches are therefore transitive: two members of a group can be further apart than the threshold. The perceptual pass is O(n²).
3. **The Duplicates tab** writes `keeperID` directly into `scanner.groups`. `DuplicateGroup.keeper` falls back to the first member, so `members` order (largest, then path) is the default choice.
4. **`Organizer.organize`** copies all records except culled ones into `destination/<layout folder>/`, dated by `ImageRecord.bestDate` (EXIF, else modification date), then writes the index.
5. **The Library tab** reads `organizer.library`, loaded at launch from `~/Library/Application Support/ImageOrganizer/index.json`.

Settings and scan results live only in memory; the index is the only persisted state.

## Known gaps between the code and its documentation

- The "already present, same size → skip" check in `organize` never fires: `uniqueTarget` only returns paths that don't exist, so re-running makes ` (2)` copies.
- Each organize run replaces the Application Support index with that run's copies only. The destination's `index.json` is never refreshed, because `copyItem` fails silently when the file exists.
- Cancelling a scan does not stop the detached hashing task; its result is discarded when it finishes.

`PLAN.md` holds the ordered plan for fixing these and tracks what is done.
