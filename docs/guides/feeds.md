---
title: "Read Feeds"
summary: "Browse your feeds in Feeds, subscribe to RSS, Atom, and JSON feeds with Add Feed or from the browser paper, show or hide each feed in Today, rename or unsubscribe with Undo, and import or export OPML subscriptions"
read_when:
  - Adding a feed or importing or exporting an OPML file
  - Browsing the articles of one feed
  - Moving from NetNewsWire
  - Showing or hiding a feed in Today
  - Renaming or unsubscribing from a feed
  - Reading or favoriting an article
  - Finding feeds on the sites of your browser history
  - Blocking a site from Sites You Read Often
---

# Read Feeds

Piper reads RSS, Atom, RSS-in-JSON, and JSON Feed. Recent unread articles of active feeds show in Today alongside open papers. Every subscribed feed appears as a folder in Feeds.

## Browse Your Feeds

The Feeds tab opens the Feeds folder. It lists Unread and Favorites first, followed by Subscriptions. The count on the Feeds tab is the total number of unread articles across feeds that are shown in Today.

Each subscription row in Feeds shows:

| Item | Content |
| --- | --- |
| Icon | The icon of the site, or the first letter of the title until Piper finds an icon. A red ring marks a feed whose last refresh failed. |
| Meta line | The site host with its posting rate from the last 4 weeks, Hidden in Today when muted, or the last fetch error. |
| Count | The number of unread articles in that feed. |

Select Unread to read all unread articles across active feeds, grouped by Today, Yesterday, This Week, and Earlier. Select Favorites to browse starred articles. Select any subscription to open its folder of articles.

To mark every unread article in the current list as read, press Shift-Command-K or select Mark All as Read in the header. Command-Z undoes the change.

## Add A Feed

Open the Add Feed prompt in any of these ways:

- Select the plus button in the header of Feeds.
- Press Shift-Command-N, choose File > Add Feed, or run Add Feed in the command palette.
- Paste a site or feed address into the capture field of Today or Notes and press Return.
- In a browser paper, select Subscribe to Site in the header or choose File > Subscribe to Site.

Type or paste a site domain, a blog page URL, or a direct feed URL in Add Feed and press Return. For example, `https://jvns.ca/atom.xml` is an Atom feed, `https://antirez.com/rss` is an RSS feed, and `https://inessential.com/feed.json` is a JSON Feed. A site domain works when its home page links to its feed. Piper discovers RSS, Atom, and JSON feeds automatically. When a site offers one feed, Piper subscribes immediately. For example, `jvns.ca` links to one Atom feed. When a site offers several feeds, the prompt lists each feed so you can select the one you want. For example, `lucumr.pocoo.org` links to an Atom feed and an RSS feed.

## Sites You Read Often

When the Add Feed prompt is empty, it lists Sites You Read Often from the last 14 days of local browser history on this Mac. Piper auto-detects one active browser (preferring your default browser when recently used, or the most recently used readable browser) instead of scanning every installed browser. It uses no AI and sends no history off your Mac:

1. Piper ranks visited hosts from the single chosen browser database.
2. Piper checks the home page of top unsubscribed hosts for a feed.
3. Select a row to subscribe, or select Ignore to hide that host from future scans.

To pick a specific browser (or turn history scanning off with None) or to block hosts and subdomains, open Settings > Feeds. Safari history requires Full Disk Access in System Settings.

## Import And Export Subscriptions

You can import and export subscriptions in OPML 2.0 format from the empty Add Feed prompt, the File menu, the More menu of Feeds, or Settings > Feeds:

- Import from NetNewsWire reads the On My Mac subscription list of NetNewsWire directly (grant Full Disk Access if macOS blocks the container, or export an OPML file from NetNewsWire).
- Import OPML File adds every feed not already in Piper and preserves OPML folder metadata.
- Export OPML File writes all current subscriptions to an OPML 2.0 file.

## Manage A Subscription

Right-click any subscription row in Feeds, or open a feed folder and use the More menu in its header:

| Action | Behavior |
| --- | --- |
| Hide in Today / Show in Today | Controls whether recent unread posts of the feed appear in Today and Feeds > Unread. You can also right-click an article in Today and choose Hide <feed> in Today. |
| Rename | Opens the Rename Feed prompt in the command palette. Custom titles persist across refreshes. |
| Refresh Feed | Fetches that feed immediately. |
| Open Site in Browser | Opens the home page of the feed in the default browser. |
| Copy Feed Address | Copies the feed URL to the clipboard. |
| Unsubscribe | Removes the feed and its articles (or press Delete on a selected feed row in Feeds). Any favorited articles of that feed are saved into Notes as links first. Select Undo in the toast within 5 seconds or press Command-Z to restore the feed and its articles. |

## Read And Favorite Articles

Select an article row to open it on a reader paper. Opening an article marks it as read, while keeping its row visible in unread lists until you close its paper. Piper prunes read articles after 30 days. It keeps the status record of a removed article for 90 days, so old posts do not return as unread. Favorited articles are never pruned.

| Key | Action |
| --- | --- |
| Return | Open the selected article on a paper |
| Space | Open the next unread article on a paper |
| K | Toggle Favorite on the article |
| B | Open the article in the default browser |
| Shift-Command-K | Mark all unread articles in the active list as read |

Use the Show As menu in the header of an article paper or the Reader / Web tabs at the bottom to switch between clean Reader text and the live web page.

## Refresh

While Piper is open, it refreshes due feeds every 30 minutes (up to 4 feeds in parallel). Select Refresh All Feeds in the header of Today or Feeds to refresh every feed immediately. When feeds fail to load, Piper backs off from 30 minutes to 2 hours, 8 hours, and 24 hours.
