# App icon

`AppIcon-source.png` is the active transparent deep-sea-metal bitmap source,
also preserved as `AppIcon-deep-sea.png`. It was created and refined using the
built-in imagegen tool. The approved gray-background preview and previous teal
icon are preserved in `Archive/`; neither is consumed by the app build.
No API key or fallback CLI was used. `scripts/build-icons.sh` exports the 16–1024
pixel representations and produces `dist/AppIcon.icns`. The app bundle embeds it
as `Contents/Resources/AppIcon.icns`; Info.plist declares CFBundleIconFile.

## Active Design And Extraction Prompts

The approved design uses a midnight navy macOS squircle, a thin satin-silver
hard disk with a large platter and short read arm, and one restrained diagonal
reflection. The finishing prompt requests half-thickness sidewalls, shallow
relief, lighter contact shadows, smooth silver instead of dense metal grain,
5 percent smaller drive, slightly raised placement, and a subtle upper-blue to
lower-navy base with a nearly invisible bevel. No badges, stars or glow.

Final transparency prompt (built-in imagegen, background-extraction):

Make the provided approved macOS app icon into its production transparent PNG
asset. Change ONLY the background outside the midnight navy rounded square:
remove all warm gray studio background and all external drop shadow, replace
with true full transparency. Preserve the navy squircle silhouette, its exact
size and 10 percent outer canvas margins, silver thin disk, read arm, silver
surface lighting, colors and geometry exactly. Do not redraw, simplify,
restyle, recolor, enlarge or change internal artwork. Smooth precise antialiased
continuous outer rounded-square edge with no white matte, no halo, no loose
pixels or debris. Entire canvas outside tile must have zero alpha. Same square
framing. One icon only.

Only format resizing is performed after imagegen. To validate all ten exported
representations and render a light/dark 16/32/64/128 px QA sheet:

```sh
bash scripts/build-icons.sh
xcrun swift -module-cache-path dist/module-cache scripts/verify-icons.swift "$PWD"
```

The QA sheet is `dist/AppIcon-size-check.png`. It is a test rendering, not app
artwork. Old DMG artifacts are preserved in `dist/icon-backup/` when replacing
the previous local preview build. None of these assets changes cleanup logic.

## Archived Teal Generation Prompt

Use case: logo-brand. Asset type: final macOS desktop app icon for Safe Clean Mac,
a local disk-space scanning and safe cleanup utility. Create ONE polished square
app icon at 1024x1024. Transparent canvas outside the icon. Centered macOS
rounded-square tile with generous 9% transparent outer margin, soft ivory/silver
ceramic material, subtle dimensional bevel and restrained shadow. Within the
tile: a beautiful teal anodized-metal compact disk-drive symbol, front-facing
with a gently sloped top, one tiny status light; integrate a crisp mint checkmark
in a small circular seal overlapping the lower-right of the drive. Clear
silhouette, strong simple forms readable at 32px, deliberate contemporary macOS
craftsmanship, subtle soft studio lighting from upper left. Palette matches an
understated productivity tool: evergreen teal, mint highlights, warm white
ceramic, neutral graphite fine details. No text, no letters, no broom, no Apple
logo, no system symbol copies, no clutter, no background scenery, no multiple
versions. This is the usable icon artwork, not a mockup screenshot.

## Archived Teal Editing Prompt

Precise icon finishing edit. Keep the existing teal metal drive, mint check seal,
white rounded macOS tile, colors, perspective and composition essentially
unchanged. Fix ONLY the outside silhouette and margin: remove every stray fleck,
ragged white scrap and fuzzy cutout remnant above or beside the tile. The ceramic
tile must have an impeccably smooth continuous rounded-square edge with clean
antialiasing. Outside the tile and its very subtle close shadow must be truly
fully transparent, with an even empty transparent margin of 10 percent on all
four sides. Do not add anything, do not change internal artwork, no text. Final
production macOS app icon, 1:1 square.

The old teal source is retained only for rollback and provenance.
