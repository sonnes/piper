#!/bin/zsh
# Starts PiperQA with the fictional data of the README images: six feeds and
# their articles, notes with highlights, a clipboard text, site icons, a
# folder named Field Notes, and the frames of the papers. A proxy serves the
# article pages of the fictional hosts, and a second server serves their images.
#
# Usage: readme-images.sh <repo-dir>
# Stop it with `qa.sh stop`, then stop the two servers (ports 18431 and 18432).
set -euo pipefail

repo=${1:?usage: readme-images.sh <repo-dir>}
HERE=${0:A:h}
QA=${QA:-/tmp/piper-qa}
SUPPORT="$QA/home/Library/Application Support/Piper"
FOLDER="$QA/Field Notes"

# Build PiperQA, and start it once so that it makes its databases.
"$HERE/../qa.sh" start "$repo" | tail -1
"$HERE/../qa.sh" stop | tail -1

python3 -I "$HERE/fixture.py" "$QA"

mkdir -p "$FOLDER/Reading" "$FOLDER/Garden"
for name in Reading/journal Reading/questions-before-reading Reading/summary-first Garden/garlic Garden/seed-list \
            Garden/frost-dates darkroom-log tide-tables thursday-talk index; do
	printf '# %s\n\nA fictional note for the README images.\n' "${name:t}" > "$FOLDER/$name.md"
done

# The frames of the feed paper, of the hero article, and of the Feeds article.
python3 -I -c '
import json, subprocess
frames = {"feed": "{{60, 500}, {540, 860}}", "entries": [
    {"key": "note:38E1D59A-B320-488C-A8BF-1FB16944AAF5", "frame": "{{620, 500}, {760, 860}}"},
    {"key": "article:http://citybirds.example/feed.xml#swifts-over-the-old-station", "frame": "{{620, 500}, {660, 740}}"}]}
subprocess.run(["defaults", "write", "com.piper.qa", "readerFrames", "-data", json.dumps(frames).encode().hex()], check=True)'

(cd "$HERE" && python3 -I proxy.py 18431 >/dev/null 2>&1 &)
python3 -I -m http.server 18432 --bind 127.0.0.1 --directory "$HERE/site/img" >/dev/null 2>&1 &
sleep 1

open -g -n -a "$QA/PiperQA.app" --env CFFIXED_USER_HOME="$QA/home" \
	--args -wikiPath "$FOLDER" -PiperQA YES -PiperQAResult "$QA/result.txt" -PiperQAProxy 127.0.0.1:18431
echo "PiperQA started with the README data. Folder: $FOLDER"
