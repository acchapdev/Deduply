app := "dist/Image Organizer.app"
# "-" signs for this Mac only. A certificate name keeps folder permissions across rebuilds.
sign_identity := "-"

# Default: list available recipes
default:
  @just --list

# Run the tests
test:
  swift test

# Run from source, without building the app bundle
run:
  swift run "Image Organizer"

# Build the double-clickable app in dist/
app:
  swift build -c release
  rm -rf "{{app}}"
  mkdir -p "{{app}}/Contents/MacOS" "{{app}}/Contents/Resources"
  cp "$(swift build -c release --show-bin-path)/Image Organizer" "{{app}}/Contents/MacOS/"
  cp Packaging/Info.plist "{{app}}/Contents/"
  cp Packaging/AppIcon.icns "{{app}}/Contents/Resources/"
  codesign --force --sign "{{sign_identity}}" "{{app}}"
  codesign --verify --strict "{{app}}"
  @echo "Built {{app}}"

# Build the app and copy it to /Applications (quit the app first)
install: app
  rm -rf "/Applications/Image Organizer.app"
  ditto "{{app}}" "/Applications/Image Organizer.app"
  @echo "Installed in /Applications"

# Redraw the icon after editing Packaging/make-icon.swift
icon:
  swift Packaging/make-icon.swift Packaging/AppIcon.icns
