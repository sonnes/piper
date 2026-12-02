"""Writes fictional feeds, articles, notes, clipboard texts, and site icons into the PiperQA home."""
import json, sqlite3, sys, time, uuid, subprocess, os

QA = sys.argv[1]
SUPPORT = f"{QA}/home/Library/Application Support/Piper"
NOW = time.time()
EPOCH_2001 = 978307200.0
def d2001(t): return t - EPOCH_2001
H = 3600; D = 86400

FEEDS = [
    # id, title, home host, color, glyph, mode
    ("http://citybirds.example/feed.xml", "City Birds", "citybirds.example", "#2F7FE0", "B", "on"),
    ("http://darkroomdiary.example/rss", "Darkroom Diary", "darkroomdiary.example", "#3A3A3F", "D", "on"),
    ("http://fieldnotes.example.com/feed", "Field Notes", "fieldnotes.example.com", "#E07B2F", "F", "on"),
    ("http://gardenletters.example/feed.xml", "Garden Letters", "gardenletters.example", "#3E9A4F", "G", "on"),
    ("http://kilnworks.example/atom.xml", "Kiln Works", "kilnworks.example", "#9A5A3A", "K", "off"),
    ("http://tidepool.example/feed", "Tidepool", "tidepool.example", "#1F9A8F", "T", "on"),
]
ARTICLES = [
    # feed index, slug, title, age in seconds, read
    (0, "swifts-over-the-old-station", "Swifts over the old station", 2.5*H, False),
    (0, "a-robin-at-the-window", "A robin at the window, every morning at seven", 9*D, False),
    (0, "counting-gulls", "Counting gulls on the harbor wall", 20*D, True),
    (1, "developing-black-and-white-film", "Developing black and white film at home", 4*H, False),
    (1, "contact-sheets", "Contact sheets on a budget", 5*H, False),
    (1, "a-second-hand-enlarger", "A second-hand enlarger", 12*D, False),
    (1, "fixing-times", "Fixing times, measured", 24*D, True),
    (2, "reading-with-a-pencil", "Reading with a pencil", 26*H, True),
    (2, "a-journal-for-quotes", "A journal for quotes", 15*D, False),
    (3, "garden-through-the-seasons", "A small garden through the seasons", 2*D, True),
    (3, "garlic-in-november", "Garlic in November", 30*H, False),
    (3, "seed-catalogs", "Reading seed catalogs in winter", 18*D, False),
    (4, "a-first-glaze", "A first glaze", 6*H, False),
    (5, "reading-the-tide-table", "Reading the tide table", 3*D, True),
    (5, "rock-pools-at-low-water", "Rock pools at low water", 7*H, False),
]

def feeds_db():
    db = sqlite3.connect(f"{SUPPORT}/Feeds.sqlite")
    db.execute("DELETE FROM articles"); db.execute("DELETE FROM feeds"); db.execute("DELETE FROM suggestions")
    for fid, title, host, *_ , mode in FEEDS:
        db.execute("INSERT INTO feeds (id, title, home, failures, next_fetch, mode) VALUES (?,?,?,0,?,?)",
                   (fid, title, f"http://{host}/", NOW + 30*D, mode))
    for fi, slug, title, age, read in ARTICLES:
        fid, _, host, *_ = FEEDS[fi]
        t = NOW - age
        db.execute("INSERT INTO articles (id, feed_id, url, title, summary, published, arrived, read) VALUES (?,?,?,?,?,?,?,?)",
                   (f"{fid}#{slug}", fid, f"http://{host}/{slug}", title, f"{title}.", t, t, 1 if read else 0))
    db.commit(); db.close()

# The link capture of the hero. readme-images.sh keeps a frame for its paper under this ID.
PENCIL_ID = "38E1D59A-B320-488C-A8BF-1FB16944AAF5"

def note(text, section="Inbox", sources=(), created=0.0, parent=None, tags=(), anchor=None, reading=None, id=None):
    n = {"id": id or str(uuid.uuid4()).upper(), "text": text, "section": section, "sources": list(sources),
         "sourceURLs": [], "isDone": False, "createdAt": d2001(NOW - created), "modifiedAt": d2001(NOW - created),
         "tags": list(tags)}
    if parent: n["parent"] = parent
    if anchor: n["anchor"] = anchor
    if reading: n["reading"] = reading
    return n

def notes_db():
    notes = []
    pencil = note("http://fieldnotes.example.com/reading-with-a-pencil", sources=["Safari"], created=26*H, id=PENCIL_ID,
                  reading={"title": "Reading with a pencil", "minutes": 4, "progress": 0.62, "block": 6,
                           "openedAt": d2001(NOW - 20*60)})
    notes.append(pencil)
    notes.append(note("Keep the source beside your notes.\n\nKeep the quote and my own words together in the journal.",
                      sources=["Safari"], created=50*60, parent=pencil["id"], tags=["highlight", "yellow"], anchor={"quote": "Keep the source beside your notes.", "block": -1, "offset": 0}))
    notes.append(note("Write the summary first, then check it against the text.", sources=["Safari"], created=40*60,
                      parent=pencil["id"], tags=["highlight", "green"],
                      anchor={"quote": "Write the summary first, then check it against the text.", "block": -1, "offset": 0}))
    garden = note("http://gardenletters.example/garden-through-the-seasons", section="Garden", sources=["Safari"], created=2*D,
                  reading={"title": "A small garden through the seasons", "minutes": 3, "progress": 0.35,
                           "openedAt": d2001(NOW - 22*H)})
    notes.append(garden)
    notes.append(note("Plant the garlic when the soil starts to cool, before the first frost.", section="Garden",
                      sources=["Safari"], created=22*H, parent=garden["id"], tags=["highlight", "yellow"],
                      anchor={"quote": "Plant the garlic when the soil starts to cool, before the first frost.", "block": -1, "offset": 0}))
    notes.append(note("Draft the outline for the reading journal. Start with the question, then collect the passages that answer it.",
                      sources=["Notes"], created=35*60))
    notes.append(note("Ask Mira about the film scanner on Thursday", sources=["Messages"], created=3*H, tags=["kept"]))
    notes.append(note("http://tidepool.example/reading-the-tide-table", section="Reading", sources=["Safari"], created=3*D,
                      reading={"title": "Reading the tide table", "minutes": 5, "progress": 0}))
    notes.append(note("Order seeds: garlic, broad beans, sweet peas", section="Garden", sources=["Reminders"], created=27*H))
    state = {"notes": notes, "sections": ["Inbox", "Garden", "Reading"], "activeSection": "Inbox"}
    blob = json.dumps(state).encode()
    db = sqlite3.connect(f"{SUPPORT}/notes.sqlite")
    db.execute("DELETE FROM state")
    db.execute("INSERT INTO state (id, version, data) VALUES (1, 2, ?)", (sqlite3.Binary(blob),))
    db.execute("DELETE FROM clipboard")
    db.execute("INSERT INTO clipboard VALUES (?,?,?,?)", (str(uuid.uuid4()).upper(), "tail -f darkroom.log", NOW - 15*60, "Terminal"))
    db.commit(); db.close()

def icons():
    folder = f"{SUPPORT}/Favicons"
    os.makedirs(folder, exist_ok=True)
    for _, _, host, color, glyph, _ in FEEDS:
        subprocess.run(["magick", "-size", "64x64", "xc:none", "-fill", color, "-draw", "roundrectangle 0,0 63,63 14,14",
                        "-fill", "white", "-font", "/System/Library/Fonts/Supplemental/Arial Bold.ttf", "-pointsize", "38", "-gravity", "center",
                        "-annotate", "+0+1", glyph, f"png:{folder}/{host}"], check=True)

feeds_db(); notes_db(); icons()
print("fixtures written")
