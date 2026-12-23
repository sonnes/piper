---
title: "Read Feeds"
summary: "Browse your feeds in Feeds, see what you read in your browser in Recently Read, subscribe to RSS, Atom, and JSON feeds with Add Feed or from the browser paper, show or hide each feed in Today, rename or unsubscribe with Undo, and import or export OPML subscriptions"
read_when:
  - Adding a feed or importing or exporting an OPML file
  - Browsing the articles of one feed
  - Moving from NetNewsWire
  - Showing or hiding a feed in Today
  - Renaming or unsubscribing from a feed
  - Reading or favoriting an article
  - Finding what you read in your browser
  - Subscribing to or ignoring a site that Piper suggests
  - Turning browser history off, or blocking a site
---

# Read Feeds

Piper reads RSS, Atom, RSS-in-JSON, and JSON Feed. Recent unread articles of active feeds show in Today alongside open papers. Piper also suggests the feeds of sites that you read in your browser. Every subscribed feed appears as a folder in Feeds.

## Browse Your Feeds

The Feeds tab opens the Feeds folder. It lists Unread, Favorites, and Recently Read first, followed by Subscriptions. The count on the Feeds tab is the total number of unread articles across feeds that are shown in Today. It does not include the posts of suggested sites.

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

## Recently Read

Recently Read, in Feeds, lists the pages that you read in your default browser in the last 7 days. It lists only pages of sites that have a feed: the sites that you subscribe to, and the sites that Piper suggests. The pages are in day groups, with the newest page first. The home page of a site does not show.

Select a page to open it on a reader paper. A page that is a post of its feed opens as an article. Each other page opens in a browser paper.

When a page that you read in the browser is a post of a feed, Piper marks the post as read. A favorite stays a favorite. If you mark the post as unread, it stays unread until you visit the page again.

Piper reads the history when it starts, and then each hour. To read it now, select Scan Again in the More menu of Recently Read. When the list is empty, it tells you why:

| Reason | What you can do |
| --- | --- |
| Piper has no access to the history | Select Open Privacy Settings, and give Piper Full Disk Access |
| Piper does not support your default browser | Select Add Feed to add a site by its address |
| Browser history is off | Select Use Browser History |
| A scan is in progress | Wait until the scan ends |
| You read no site with a feed, or no post of one | Select Add Feed to add a site by its address |

## Suggested Sites

Piper suggests the sites that you read most in the last 7 days, that have a feed, and that you do not subscribe to. Unread in Today shows the newest unread post of at most three of these sites, with "Not subscribed" after the name of the site. See [Capture notes](capture.md#today). The pages of a suggested site also show in Recently Read.

Each row of a suggested site has these actions. They are also in the context menu of the row:

| Action | Behavior |
| --- | --- |
| Subscribe | Subscribes to the feed. If the site has several feeds, Add Feed opens and lists them. |
| Ignore <site> | Removes the posts and the pages of the site. Piper does not suggest the site again. |

Undo shows for 5 seconds after each action, and Command-Z also undoes it.

In Today, Subscribe always shows. To show the other buttons of a row, move the pointer over the row, or select it with the keyboard. An open post of a suggested site also has a bar at the bottom of its paper, with the number of pages that you read this week, the posting rate, and Subscribe.

Piper stops the suggestion of a site that you did not visit in the last 7 days. The feed of a suggested site does not show in Subscriptions, in Go to File, or in an OPML export. To follow a site that you ignored, subscribe to it with Add Feed.

## Browser History

Piper reads the history of your default browser only. It supports Safari, Chrome, Arc, Dia, Brave, Edge, Chromium, Firefox, and Zen. If the browser has several profiles, Piper reads the profile that you used last. Piper uses no AI for this, and the history does not leave your Mac.

To find feeds, Piper loads the home page of each site that you read most, at most once a week. It also loads the feed of each suggested site.

Settings > Feeds has these controls:

| Control | Behavior |
| --- | --- |
| Use Browser History | Turns the history on or off. It is on by default. When you turn it off, Piper removes the suggested sites and the pages of Recently Read. Ignored sites stay ignored. |
| Open Privacy Settings | Shows while Piper has no access to the history. Safari needs Full Disk Access in System Settings. |
| Check Again | Looks for your default browser and its history again |
| Scan Again | Reads the history now |
| Blocked Sites | The sites that Piper never reads from the history, with one host on each line. A block also covers each subdomain. |

Blocked Sites starts with a list of mail, document, sign-in, payment, and adult sites. A block of a listed adult site covers the site under each top-level domain, such as `.org` for `.com`. Piper never reads private addresses, such as `localhost`.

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
| Unsubscribe | Removes the feed and its articles (or press Delete on a selected feed row in Feeds). Any favorited articles of that feed are saved into Notes as links first. Piper then ignores the site, so it does not suggest it. Select Undo in the toast within 5 seconds or press Command-Z to restore the feed and its articles. |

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
