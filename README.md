<p align="center"><img src="branding/vectorlook-icon-256.png" width="128" alt="VectorLook icon"></p>

# VectorLook: Quick Look for DXF and CorelDRAW files

A small macOS app that adds:

- **Spacebar previews** for `.dxf` and `.cdr` files in Finder, Mail, open dialogs and anywhere Quick Look works.
- **Finder thumbnails** (icon view, gallery view, column previews) for the same files.

Requires macOS 13 Ventura or newer.

## Install with Homebrew

```bash
brew install --cask shripalmehta/tap/vectorlook
```

Or add the tap once, then use the short name from then on:

```bash
brew tap shripalmehta/tap
brew trust shripalmehta/tap
brew install --cask vectorlook
```

(Newer Homebrew versions only install from taps you've trusted. The one-line command
above trusts the cask for you.)

### One-time Gatekeeper step

VectorLook is free and isn't notarized by Apple (that needs a paid developer account), so
macOS blocks it until you OK it once. Do **one** of these:

- **Terminal:** `xattr -dr com.apple.quarantine /Applications/VectorLook.app`, then
  `open /Applications/VectorLook.app`
- **System Settings:** open VectorLook from Applications. When macOS says it can't verify
  the app, go to **System Settings → Privacy & Security**, scroll down, click
  **Open Anyway**, and confirm.

Opening the app once registers the Quick Look extensions. After that, select a `.dxf` or
`.cdr` in Finder and press Space.

Update with `brew upgrade --cask vectorlook` (repeat the Gatekeeper step after each update).
Uninstall with `brew uninstall --cask vectorlook`.

## Build from source

You need Xcode (free, from the App Store); no Apple developer account is needed.

```bash
git clone https://github.com/shripalmehta/vectorlook
cd vectorlook
./build.sh
```

The script builds the app, copies it to `~/Applications/VectorLook.app`, registers the two
Quick Look extensions and resets the Quick Look cache. Then select a `.dxf` or `.cdr` in
Finder and press Space.

If previews don't appear:

1. Open **System Settings → General → Login Items & Extensions**, scroll to
   **Quick Look** (or *Extensions → Quick Look* on macOS 13), and turn on
   *VectorLook Preview* and *VectorLook Thumbnail*.
2. Run `qlmanage -r && qlmanage -r cache` in Terminal, then relaunch Finder
   (Option-right-click the Finder icon → Relaunch).
3. Check which type macOS gives your file: `mdls -name kMDItemContentType file.dxf`.
   If it's not one of the types in `project.yml` → `QLSupportedContentTypes`, add it to
   both extension lists and run `./build.sh` again (install XcodeGen with
   `brew install xcodegen` so the project is regenerated).

You can also open a preview from Terminal with `qlmanage -p ~/path/diwali_01.dxf`.

If you built from source, uninstall by deleting `~/Applications/VectorLook.app` and running `qlmanage -r`.

## What it shows

### DXF

The DXF is drawn as thin (hairline-style) strokes on white, in each layer's colour,
fitted to the window. The preview is a vector PDF, so zooming in stays sharp. A caption
gives the file name, real size from the drawing units (e.g. `26.25 × 25.38 mm`), path count, and
any entity types it couldn't draw.

Drawn: `LINE`, `LWPOLYLINE` (including bulge arcs), `POLYLINE` (2D/3D), `CIRCLE`, `ARC`,
`ELLIPSE`, `SPLINE` (NURBS control points or fit points), `SOLID`/`TRACE`/`3DFACE`
outlines, `INSERT` (nested blocks with scale, rotation, mirroring and arrays) and
`DIMENSION` geometry. Layers that are off or frozen are hidden; paper space is ignored.

Not drawn: `TEXT`, `MTEXT`, `HATCH` fills, `IMAGE`, 3D meshes. Binary DXF isn't supported
(ASCII DXF, the usual kind, is).

### CDR (CorelDRAW)

There is no public CorelDRAW renderer, so VectorLook shows the **preview image CorelDRAW
saves inside every .cdr**:

- CorelDRAW X4 and newer (`.cdr` is a zip): `metadata/thumbnails/thumbnail.bmp`.
- CorelDRAW 3 to X3 (RIFF format): the `DISP` thumbnail chunk.

That image is low resolution (often around 256 px), so the preview is a faithful
"what's in this file" view, not a zoomable vector. The caption shows the CorelDRAW version
the file was saved with. Files saved without a thumbnail show a short message instead,
and Finder keeps the normal icon.

## Project layout

```
project.yml                 XcodeGen spec (VectorLook.xcodeproj is generated from it)
VectorLook.xcodeproj        ready to open in Xcode
build.sh                    build + install + register (from source)
.github/workflows/          release build when VERSION changes
VERSION                     current release number
App/                        host app (a single info window) + UTI declarations
PreviewExtension/           QLPreviewProvider → one-page PDF
ThumbnailExtension/         QLThumbnailProvider → CoreGraphics drawing
Shared/Renderer.swift       CoreGraphics drawing used by both extensions
Sources/VectorLookCore/     platform-independent parsers (DXF, CDR, ZIP, DEFLATE)
Sources/vlcheck/            command-line checker: DXF → SVG, CDR → thumbnail
Tests/                      unit tests + small DXF/CDR fixtures
```

The parsers have no dependencies and also build on Linux, so they can be tested without a Mac:

```bash
swift test
swift run vlcheck diwali_01.dxf out.svg     # summary + SVG of what the preview will draw
swift run vlcheck design.cdr thumb.bmp      # pull out a CDR's embedded preview
```

## Releasing a new version

Change the number in the `VERSION` file (for example to `1.0.1`) and push to `main`.
GitHub Actions builds a universal (Apple silicon + Intel) app, zips it and publishes it as
release `v1.0.1`.

Then update `version` and `sha256` in `Casks/vectorlook.rb` in
[shripalmehta/homebrew-tap](https://github.com/shripalmehta/homebrew-tap). The checksum is
in the `.sha256` file attached to the release.

The app is signed ad hoc, not with a paid Apple Developer ID, which is why the Gatekeeper
step above is needed. With a developer account you could sign and notarize it and skip that
step.
