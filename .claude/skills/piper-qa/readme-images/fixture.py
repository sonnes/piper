"""Writes fictional feeds, articles, notes, an agent session, and site icons into the PiperQA home."""
import json, sqlite3, sys, time, uuid, subprocess, os

QA = sys.argv[1]
SUPPORT = f"{QA}/home/Library/Application Support/Piper"
FOLDER = f"{QA}/Field Notes"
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
    # feed index, slug, title, author, age in seconds, read
    (0, "swifts-over-the-old-station", "Swifts over the old station", "Ana Lindqvist", 2.5*H, False),
    (0, "a-robin-at-the-window", "A robin at the window, every morning at seven", "Ana Lindqvist", 9*D, False),
    (0, "counting-gulls", "Counting gulls on the harbor wall", "Ana Lindqvist", 20*D, True),
    (1, "developing-black-and-white-film", "Developing black and white film at home", "Theo Marsh", 4*H, False),
    (1, "contact-sheets", "Contact sheets on a budget", "Theo Marsh", 5*H, False),
    (1, "a-second-hand-enlarger", "A second-hand enlarger", "Theo Marsh", 12*D, False),
    (1, "fixing-times", "Fixing times, measured", "Theo Marsh", 24*D, True),
    (2, "reading-with-a-pencil", "Reading with a pencil", "Mira Okafor", 26*H, True),
    (2, "a-journal-for-quotes", "A journal for quotes", "Mira Okafor", 15*D, False),
    (3, "garden-through-the-seasons", "A small garden through the seasons", "June Albright", 2*D, True),
    (3, "garlic-in-november", "Garlic in November", "June Albright", 30*H, False),
    (3, "seed-catalogs", "Reading seed catalogs in winter", "June Albright", 18*D, False),
    (4, "a-first-glaze", "A first glaze", "Sam Ito", 6*H, False),
    (5, "reading-the-tide-table", "Reading the tide table", "Ines Duarte", 3*D, True),
    (5, "rock-pools-at-low-water", "Rock pools at low water", "Ines Duarte", 7*H, False),
]

# The link note of the hero. readme-images.sh keeps a frame for its paper under this ID.
PENCIL_ID = "38E1D59A-B320-488C-A8BF-1FB16944AAF5"
# The agent session of claude-session.png. readme-images.sh keeps a frame for its paper under this ID.
SESSION_ID = "5B0D7C2E-4F7A-4E0B-9C1D-2A6E8F3B7D10"

def feeds():
    for fid, title, host, *_, mode in FEEDS:
        db.execute("INSERT INTO feeds (id, title, home_url, mode, failures, next_fetch) VALUES (?,?,?,?,0,?)",
                   (fid, title, f"http://{host}/", mode, NOW + 30*D))
    for fi, slug, title, author, age, read in ARTICLES:
        fid, _, host, *_ = FEEDS[fi]
        t = NOW - age
        aid = f"{fid}#{slug}"
        db.execute("INSERT INTO articles (article_id, feed_id, unique_id, title, summary, url, authors, date_published) "
                   "VALUES (?,?,?,?,?,?,?,?)",
                   (aid, fid, slug, title, f"{title}.", f"http://{host}/{slug}", json.dumps([{"name": author}]), t))
        db.execute("INSERT INTO statuses (article_id, state, date_arrived) VALUES (?,?,?)",
                   (aid, "read" if read else "unread", t))

def note(body, folder="Notes", title=None, url=None, source=None, created=0.0, id=None):
    t = NOW - created
    db.execute("INSERT INTO notes (id, folder, title, body, url, source, created_at, modified_at) VALUES (?,?,?,?,?,?,?,?)",
               (id or str(uuid.uuid4()).upper(), folder, title, body, url, source, t, t))

def notes():
    note("", title="Reading with a pencil", url="http://fieldnotes.example.com/reading-with-a-pencil",
         source="Safari", created=26*H, id=PENCIL_ID)
    note("", folder="Garden", title="A small garden through the seasons",
         url="http://gardenletters.example/garden-through-the-seasons", source="Safari", created=2*D)
    note("Draft the outline for the reading journal. Start with the question, then collect the passages that answer it.",
         source="Notes", created=35*60)
    note("Ask Mira about the film scanner on Thursday", source="Messages", created=3*H)
    note("", folder="Reading", title="Reading the tide table", url="http://tidepool.example/reading-the-tide-table",
         source="Safari", created=3*D)
    note("Order seeds: garlic, broad beans, sweet peas", folder="Garden", source="Reminders", created=27*H)
    note("Plant the garlic when the soil starts to cool, before the first frost.", folder="Garden",
         source="Safari", created=22*H)

def session():
    link = "http://fieldnotes.example.com/reading-with-a-pencil"
    created = d2001(NOW - 40*60)
    blocks = [
        {"user": {"id": "u1", "text": "Compare this article with my reading journal. What should I change in my template?",
                  "context": [link]}},
        {"toolCall": {"_0": {"id": "t1", "name": "Read", "detail": "Reading/journal.md", "kind": "read",
                             "path": "Reading/journal.md", "isFinished": True}}},
        {"toolCall": {"_0": {"id": "t2", "name": "Fetch", "detail": link, "kind": "fetch", "isFinished": True}}},
        {"assistant": {"id": "a1", "text":
            "Your journal already follows most of the article. Each entry starts with a question, "
            "and each quote has a line in your own words.\n\nTwo parts are missing:\n\n"
            "1. **A summary from memory.** The article asks you to write the summary before you look at the "
            "highlights. Your entries have no summary.\n"
            "2. **A return date.** The article suggests a second visit a week later. Only one entry has a task for that.\n\n"
            "Do you want me to add a Template section with these parts to `Reading/journal.md`?"}},
        {"result": {"id": "r1", "_1": {"text": "", "durationMs": 18000, "costUSD": 0.04}}},
    ]
    snapshot = {"id": SESSION_ID, "folder": FOLDER, "agentID": "claude-code", "model": "sonnet", "state": "idle",
                "createdAt": created, "updatedAt": created + 18, "unread": False, "blocks": blocks}
    db.execute("INSERT INTO sessions (id, folder, agent_id, state, unread, data, updated_at) VALUES (?,?,?,?,?,?,?)",
               (SESSION_ID, FOLDER, "claude-code", "idle", 0, json.dumps(snapshot), NOW - 40*60 + 18))

def icons():
    folder = f"{SUPPORT}/Favicons"
    os.makedirs(folder, exist_ok=True)
    for _, _, host, color, glyph, _ in FEEDS:
        subprocess.run(["magick", "-size", "64x64", "xc:none", "-fill", color, "-draw", "roundrectangle 0,0 63,63 14,14",
                        "-fill", "white", "-font", "/System/Library/Fonts/Supplemental/Arial Bold.ttf", "-pointsize", "38", "-gravity", "center",
                        "-annotate", "+0+1", glyph, f"png:{folder}/{host}"], check=True)

db = sqlite3.connect(f"{SUPPORT}/piper.sqlite")
for table in ("statuses", "articles", "feeds", "suggestions", "notes", "sessions"):
    db.execute(f"DELETE FROM {table}")
feeds(); notes(); session()
db.commit(); db.close()
icons()
print("fixtures written")
