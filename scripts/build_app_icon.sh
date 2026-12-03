#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
# Render the original square SVG canvas. Its rectangular five-polygon mark is
# uniformly scaled by the SVG transform; never stretch a cropped bitmap to fit.
convert -background white -density 192 DesignSources/app-icon.svg \
  -resize 1024x1024 -alpha off -strip PNG24:App/Assets.xcassets/AppIcon.appiconset/AppIcon.png

# The explicit flat Icon Composer layer uses the same original opaque pixels.
cp App/Assets.xcassets/AppIcon.appiconset/AppIcon.png App/EntrixyIcon.icon/Assets/Original.png
