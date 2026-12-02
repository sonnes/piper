"""Writes the page of a social image: the app icon, the name, the tagline, and the two papers of the hero.

Usage: social.py <width> <height> <page.html>. The page reads icon.png, feed-a.png, and reader-a.png from its folder.
"""
import sys
w, h, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
s = h / 630  # Both images keep the layout of the 1200x630 image, scaled by height.
html = f"""<!doctype html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;width:{w}px;height:{h}px;overflow:hidden}}
body{{background:linear-gradient(135deg,#F7F8FB 0%,#EDEFF4 100%);font-family:-apple-system,'SF Pro Display',sans-serif;position:relative}}
.icon{{position:absolute;left:{36*s}px;top:{40*s}px;width:{94*s}px;height:{94*s}px}}
h1{{position:absolute;left:{36*s}px;top:{148*s}px;margin:0;font-size:{84*s}px;font-weight:800;letter-spacing:-{2*s}px;color:#14161C}}
.tag{{position:absolute;left:{38*s}px;top:{262*s}px;font-size:{27*s}px;line-height:1.42;color:#1E2129}}
.meta{{position:absolute;left:{38*s}px;top:{448*s}px;font-size:{15*s}px;font-weight:500;color:#4F46E5}}
img.p{{position:absolute;filter:drop-shadow(0 {6*s}px {18*s}px rgba(20,22,40,.16))}}
.reader{{left:{w-310*s}px;top:{48*s}px;width:{468*s}px}}
.feed{{left:{w-648*s}px;top:{110*s}px;width:{357*s}px}}
</style></head><body>
<img class="icon" src="icon.png">
<h1>Piper</h1>
<div class="tag">Capture text.<br>Highlight articles.<br>Read your feeds.</div>
<div class="meta">Native macOS · Local SQLite</div>
<img class="p reader" src="reader-a.png">
<img class="p feed" src="feed-a.png">
</body></html>"""
open(out, "w").write(html)
