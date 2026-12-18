#!/bin/zsh
# Starts PiperQA with the fictional data of the README images: six feeds and
# their articles, notes and links, a Claude Code session, site icons, a folder
# named Field Notes with a reading journal, and the frames of the papers. A proxy serves the
# article pages of the fictional hosts, and a second server serves their images.
#
# Usage: [FEED_HEIGHT=740] readme-images.sh <repo-dir>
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
for name in Reading/questions-before-reading Reading/summary-first Garden/garlic Garden/seed-list \
            Garden/frost-dates darkroom-log tide-tables thursday-talk index; do
	printf '# %s\n\nA fictional note for the README images.\n' "${name:t}" > "$FOLDER/$name.md"
done
cat > "$FOLDER/Reading/journal.md" <<'MD'
---
status: active
tags: [reading, habits]
---
# Reading journal

A short entry for each article that changed how I work. Each entry starts with the question that sent me to it.

## Reading with a pencil

Source: [Reading with a pencil](http://fieldnotes.example.com/reading-with-a-pencil) by Mira Okafor

**Question:** Why do my notes not help me a week later?

> Keep the source beside your notes.

The effort of explaining an idea shows the parts that you do not yet understand. This is the part I skip most often.

- [x] Write the question before I open the article
- [x] Keep two or three quotes, each with one line of my own
- [ ] Write the summary before I look at the highlights
MD

# The frames of the feed paper, of the hero article, of the Feeds article, of the file, and of the session.
# FEED_HEIGHT sets the height of the feed paper: 860 for hero.jpg, 740 for the other images.
FEED_HEIGHT=${FEED_HEIGHT:-860} python3 -I -c '
import json, os, subprocess
frames = {"feed": "{{60, 500}, {540, %s}}" % os.environ["FEED_HEIGHT"], "entries": [
    {"key": "note:38E1D59A-B320-488C-A8BF-1FB16944AAF5", "frame": "{{620, 500}, {760, 860}}"},
    {"key": "article:http://citybirds.example/feed.xml#swifts-over-the-old-station", "frame": "{{620, 500}, {660, 740}}"},
    {"key": "file", "frame": "{{620, 500}, {660, 740}}"},
    {"key": "session:5B0D7C2E-4F7A-4E0B-9C1D-2A6E8F3B7D10", "frame": "{{620, 500}, {660, 740}}"}]}
subprocess.run(["defaults", "write", "com.piper.qa", "readerFrames", "-data", json.dumps(frames).encode().hex()], check=True)'

(cd "$HERE" && python3 -I proxy.py 18431 >/dev/null 2>&1 &)
python3 -I -m http.server 18432 --bind 127.0.0.1 --directory "$HERE/site/img" >/dev/null 2>&1 &
sleep 1

open -g -n -a "$QA/PiperQA.app" --env CFFIXED_USER_HOME="$QA/home" \
	--args -wikiPath "$FOLDER" -PiperQA YES -PiperQAResult "$QA/result.txt" -PiperQAProxy 127.0.0.1:18431
echo "PiperQA started with the README data. Folder: $FOLDER"
