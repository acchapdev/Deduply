# Image Organizer (macOS, SwiftUI)

Find duplicates across mounted NAS shares and external drives, pick a keeper
per group, then copy everything into one destination organised by capture
date. **Copy-only: sources are never moved or deleted.** Culled duplicates
are simply excluded from the copy.

## Build & run from the CLI (on your Mac)

Requires macOS 14+ and Xcode / the Swift toolchain (Command Line Tools are
enough — no Xcode project needed). Run these commands from the repository
root. Logs are saved under `logs/`; `pipefail` ensures that `tee` does not
hide a failed Swift command.

```sh
cd ~/dev/Deduply
mkdir -p logs
set -o pipefail
swift package clean
swift build 2>&1 | tee "logs/build-$(date +%Y%m%d-%H%M%S).log"
swift run "Image Organizer" 2>&1 | tee "logs/run-$(date +%Y%m%d-%H%M%S).log"
```

### Double-clickable app

Needs [`just`](https://just.systems) (`brew install just`):

```sh
just app        # builds dist/Image Organizer.app
just install    # builds it and copies it to /Applications
```

The app is signed for the Mac it was built on only; sharing it with others
needs a Developer ID certificate and notarization. macOS may ask again for
folder access after a rebuild. To avoid that, sign with your own certificate:
`just sign_identity="Apple Development" install`.

## How it works

1. **Scan** — Add one or more folders. Mounted SMB/NFS shares and external
   drives appear under `/Volumes` and can be added from the Scan tab.
   The app walks them recursively, reads EXIF capture dates (falling back
   to file modification date), computes a SHA-256 and a 64-bit perceptual
   difference hash (dHash) for every image. A destination folder inside a
   scanned folder is skipped if it was chosen before scanning. The last
   destination is remembered between launches.
2. **Duplicates** — Switchable modes: exact (SHA-256), near-duplicates
   (dHash Hamming distance ≤ tolerance, default 6), or both. Each group
   shows thumbnails plus path, date, size, dimensions and hashes. Pick a
   keeper per group (or “keep newest / keep largest” for all groups).
3. **Organize** — Copies keepers + all unique images into
   `destination/YYYY/MM/DD/` (layout is configurable). Name collisions get
   ` (2)`, ` (3)`…; identical files already present (same SHA-256) are
   skipped, so re-running is safe. An `index.json` in the destination and
   one in `~/Library/Application Support/ImageOrganizer/` are updated on
   every run and keep entries from earlier runs.
4. **Library** — Search the organized index by filename/path, date range
   and format; click a thumbnail to open it.

## Notes / limits

- Remote access is via mounted volumes (`/Volumes`), not a built-in SMB
  client — mount the NAS in Finder first. This covers SMB, NFS and AFP.
- Near-duplicate grouping is fast up to a tolerance of 12 bits. Above that it
  compares every pair: a second or two for 100k photos, more beyond that.
- RAW files are hashed and date-stamped, but dHash thumbnails depend on
  macOS being able to render them (Quick Look / ImageIO); if a RAW has no
  perceptual hash it can still match exactly.
