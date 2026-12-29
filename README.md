# Image Organizer (macOS, SwiftUI)

Find duplicates across mounted NAS shares and external drives, pick a keeper
per group, then copy everything into one destination organised by capture
date. **Copy-only: sources are never moved or deleted.** Culled duplicates
are simply excluded from the copy.

## Build & run (on your Mac)

Requires macOS 13+ and Xcode / the Swift toolchain (Command Line Tools are
enough — no Xcode project needed):

```sh
cd ImageOrganizer
swift run
```

To make a double-clickable app bundle, open the folder in Xcode
(File → Open… → choose `Package.swift`), run the `Image Organizer` scheme,
then Product → Archive, or just use `swift run` and add it to Dock via
`swift build -c release`.

## How it works

1. **Scan** — Add one or more folders. Mounted SMB/NFS shares and external
   drives appear under `/Volumes` and can be added from the Scan tab.
   The app walks them recursively, reads EXIF capture dates (falling back
   to file modification date), computes a SHA-256 and a 64-bit perceptual
   difference hash (dHash) for every image.
2. **Duplicates** — Switchable modes: exact (SHA-256), near-duplicates
   (dHash Hamming distance ≤ tolerance, default 6), or both. Each group
   shows thumbnails plus path, date, size, dimensions and hashes. Pick a
   keeper per group (or “keep newest / keep largest” for all groups).
3. **Organize** — Copies keepers + all unique images into
   `destination/YYYY/MM/DD/` (layout is configurable). Name collisions get
   ` (2)`, ` (3)`…; files already present with the same size are skipped.
   An `index.json` is written into the destination and into
   `~/Library/Application Support/ImageOrganizer/`.
4. **Library** — Search the organized index by filename/path, date range
   and format; click a thumbnail to open it.

## Notes / limits

- Remote access is via mounted volumes (`/Volumes`), not a built-in SMB
  client — mount the NAS in Finder first. This covers SMB, NFS and AFP.
- Perceptual grouping is O(n²) Hamming comparisons; fine for thousands of
  photos. For 100k+ files, add a blocking pass in `Scanner.group`.
- RAW files are hashed and date-stamped, but dHash thumbnails depend on
  macOS being able to render them (Quick Look / ImageIO); if a RAW has no
  perceptual hash it can still match exactly.
