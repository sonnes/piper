#!/bin/zsh
# Renders docs/images/og-image.png (1200x630) and docs/images/social-preview.png
# (1280x640) from docs/images/hero.jpg, with headless Chrome.
#
# Usage: social.sh <repo-dir>
set -euo pipefail

repo=${1:?usage: social.sh <repo-dir>}
HERE=${0:A:h}
WORK=${SOCIAL_WORK:-/tmp/piper-social}
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
DESK='rgb(244,244,245)'
mkdir -p "$WORK"
cp "$HERE/social.py" "$repo/Resources/AppIcon.png" "$WORK/"
mv "$WORK/AppIcon.png" "$WORK/icon.png"

# The two papers are the two largest white areas of the hero: the feed paper, then the reader paper.
boxes=("${(@f)$(magick "$repo/docs/images/hero.jpg" -colorspace gray -threshold 99% \
	-define connected-components:verbose=true -define connected-components:area-threshold=200000 \
	-connected-components 4 null: | awk '$NF == "gray(255)" { print $2 }' | sort -t+ -k2 -n)}")
feed=${boxes[1]}
reader=${boxes[2]}
fw=${${feed%%x*}}; fh=${${feed#*x}%%+*}; fx=${${feed#*+}%%+*}; fy=${feed##*+}
tabs=80  # The column of tabs at the left of the feed paper, in pixels.

# The feed paper with its tabs, and the reader paper, each with clear rounded edges.
magick "$repo/docs/images/hero.jpg" -crop "$((fw + tabs))x${fh}+$((fx - tabs))+${fy}" +repage "$WORK/feed.png"
magick "$repo/docs/images/hero.jpg" -crop "$reader" +repage "$WORK/reader.png"
magick "$WORK/feed.png" -fuzz 3% -fill black -opaque "$DESK" -fill white +opaque black \
	-crop "${tabs}x${fh}+0+0" +repage "$WORK/tabsmask.png"
magick -size "$((fw + tabs))x${fh}" xc:black -fill white -draw "roundrectangle $tabs,0 $((fw + tabs - 1)),$((fh - 1)) 40,40" \
	"$WORK/tabsmask.png" -geometry +0+0 -compose lighten -composite "$WORK/feedmask.png"
magick "$WORK/feed.png" "$WORK/feedmask.png" -alpha off -compose copy-opacity -composite "$WORK/feed-a.png"
rw=${reader%%x*}; rh=${${reader#*x}%%+*}
magick -size "${rw}x${rh}" xc:black -fill white -draw "roundrectangle 0,0 $((rw - 1)),$((rh - 1)) 40,40" "$WORK/readermask.png"
magick "$WORK/reader.png" "$WORK/readermask.png" -alpha off -compose copy-opacity -composite "$WORK/reader-a.png"

render() {
	python3 -I "$WORK/social.py" "$1" "$2" "$WORK/$3.html"
	"$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
		--window-size="$1,$2" --screenshot="$repo/docs/images/$3.png" "file://$WORK/$3.html" 2>/dev/null
}
render 1200 630 og-image
render 1280 640 social-preview
echo "Rendered docs/images/og-image.png and docs/images/social-preview.png"
