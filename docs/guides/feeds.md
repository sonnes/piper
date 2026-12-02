---
title: "Read Feeds"
summary: "Browse your feeds on the Feeds tab, read Hacker News and its comments on the Hacker News tab, subscribe to RSS, Atom, and JSON feeds on Sources, choose how each feed reaches Today, import NetNewsWire subscriptions, and keep articles"
read_when:
  - Adding a feed or importing an OPML file
  - Browsing the articles of one feed
  - Reading Hacker News or the comments of a story
  - Moving from NetNewsWire
  - Choosing how often a feed shows in Today
  - Reading or keeping an article
  - Finding feeds on the sites of your history
  - Blocking a site from Sites You Read Often
  - Giving Piper access to Safari history
---

# Read Feeds

Piper reads RSS, Atom, RSS-in-JSON, and JSON Feed. The new articles of your feeds show in Today, with your notes and links. See [Capture notes](capture.md#today). Sources is the only place where you add, set, and remove feeds.

## Browse Your Feeds

The Feeds tab comes after Today on the feed paper. Its index shows All Unread first, then each feed with its site icon, its title, and its number of unread articles, then Sources. The count on the tab is the number of unread articles of all feeds.

A click on the Feeds tab shows All Unread. To show the Feeds index, press Left Arrow. Select All Unread to show the unread articles of every feed. Select a feed to show its articles, or select Sources to add and manage feeds.

When the Feeds tab shows a list, the title of the paper is "Feeds · " with the scope, such as "Feeds · All Unread". Select the title to open the scope menu. The menu has the same entries as the Feeds index. To show the index again, press Left Arrow. A click on the active Feeds tab shows All Unread again.

### All Unread

The Feeds tab opens on All Unread. All Unread shows each unread article of each feed that is not Off, with no date limit. The groups are Today, Yesterday, This Week, and Earlier, with the newest article first.

Earlier shows the first 3 articles of each feed. To show the other articles of a feed, select "Show N more from" and the feed title.

The article keys and actions of the list of one feed also work in All Unread. An article that you read stays in the list until the list shows again. In a feed or in Sources, press Escape to show All Unread again.

## Read Hacker News

The Hacker News tab shows the top 30 stories of the front page of Hacker News, in the order of the front page. Piper keeps the stories in memory until it quits. It saves no story, no comment, and no read mark.

To show the tab, click Hacker News, press Command-3, or choose Window > Hacker News. Piper loads the stories the first time that the tab shows. To load them again, select the refresh button (a circular arrow).

Each row shows the title, the points, the author, and the site of the link. The comment button at the end of the row shows the count of comments.

| Key | Action |
| --- | --- |
| Up Arrow, Down Arrow | Move the selection |
| Return | Open the selected story on a paper |
| C | Show the comments of the story on a paper |
| K | Keep the story |
| B | Open the story in the browser |

Right-click a story for Open as Paper, Show Comments, Keep, Open in Browser, Open on Hacker News, and Copy Link. An Ask HN post has no link, so Return shows its comments.

### Read The Comments

The comments paper shows the story title, the text of an Ask HN post, and the comments as a tree. A reply shows under its parent. A thread line runs down from each comment, past all of its replies. The comments of the author of the story have an OP mark. The top comments have the order of the story page. The replies have the order that hn.algolia.com gives.

- To collapse a comment and its replies, click its thread line, or select the minus button at the top of the line. A collapsed comment shows its count of replies.
- To expand the comment again, select the plus button.
- To show the comments from a story paper, select the Comments button, or press C.
- To open the page of the story on Hacker News, select the Safari button, or press B.

To scroll the comments, press Up Arrow or Down Arrow. To scroll one screen, press Page Up or Page Down.

Piper reads the comments again each time that the comments paper opens.

### Keep A Story

Keep saves the story as a kept link capture. The source of the capture is "Hacker News". Keep is the only way to save a story. Piper also saves the site icons of the rows, as it does for each feed.

## Open Sources

Do one of these steps:

- On the Feeds index, select Sources.
- On the feed paper, press Command-2.
- Choose Window > Feeds, or choose Feeds in the command palette.
- In the More menu of the feed paper, choose Add Feed. Sources opens with the cursor in its address field.
- Press Shift-Command-N, or choose File > Add Feed. Sources opens with the cursor in its address field.
- In the command palette, choose Add Feed.
- Paste the address of a site or a feed in the capture field of Today, then press Return. Sources opens and looks for the feeds at that address.

Sources lists each feed with these items:

| Item | Content |
| --- | --- |
| Icon | The icon of the site, or the first letter of the title until Piper finds an icon |
| Rate | The posts in a week, or in a month for a quiet feed, from the last 4 weeks |
| Keep rate | The part of the posts that you kept as link captures |
| Mode | How the posts of the feed reach Today |

Select the title of a feed to show all of its articles. Right-click a feed for Show Posts, Open Site in Browser, Copy Feed Address, and Remove Source. Remove Source removes the feed and its articles.

## Choose How A Feed Reaches Today

Each feed has one mode. Piper saves the mode with the feed.

| Mode | Today shows |
| --- | --- |
| Every post | One row for each new article |
| Best | One row for each article on a quiet day. On a busy day, the 2 best articles get rows, and the others go into a digest row. |
| Digest | One digest row for each day with new articles |
| Off | No rows. The articles stay on Sources. |

A day with more than 3 new articles from one feed is a busy day. A digest row shows the feed title, the count of new articles, and the first titles, for example "Fieldstone Weekly · 9 new".

To change the mode, select it on Sources. You can also right-click an article or a digest row in Today, and choose Show Posts.

### How Piper Finds The Best Articles

Piper gives each article a score from 0 to 1. The score uses only data on your Mac. Piper sends no request and uses no AI for it. The score has these parts:

- The keep rate of the feed.
- The visits to the site of the article in your recent browser history.
- The words of the title that are also in the names of the files in your active folder.

An article with a score of 0.25 or more is a best article. Its row says "matches your reading".

## Add A Feed

1. Open Sources.
2. Paste or type the address of a site or of a feed in the add field.
3. Press Return, or select Find Feeds.
4. Select Add on the feed that you want.

## Import Subscriptions

1. Open Sources.
2. Open the Import menu.
3. To import the subscriptions of NetNewsWire, choose Import from NetNewsWire.
4. To import another OPML file, choose Import OPML File, and select the file.

Piper reads the On My Mac account of NetNewsWire. The import adds each feed one time and skips the feeds that Piper has. The import does not copy articles, read marks, or stars. Piper does not read NetNewsWire after the import.

If Piper cannot read the NetNewsWire file, give Piper Full Disk Access. You can also export the subscriptions from NetNewsWire as an OPML file, and import that file.

## Read Articles

Select an article row in Today to read it on a reader paper. Select a digest row, then press Return, to show the articles of that feed. The reader paper is the same reader as a link capture. The Reader tab shows the article as clean text, and the Web tab shows the original page.

![The Sources list of the Feeds tab with fictional feeds and their site icons, beside an article in the Reader tab](../images/feeds.png)

When you open an article on a paper or in the browser, Piper marks it as read. You cannot undo this mark. An article stays in Today for 7 days. Piper removes a read article 30 days after it arrives, unless you kept it.

The list of one feed has these keys:

| Key | Action |
| --- | --- |
| Return | Open the selected article on a paper |
| Space | Open the next unread article on a paper |
| K | Keep the article |
| B | Open the article in the browser |
| Shift-Command-K | Mark all articles in the list as read. File > Mark All as Read does the same. |

K and B also act on an article paper with the focus. The toolbar of an article paper has Keep. Right-click an article in the list for Mark as Read, Keep, Open in Browser, and Copy Link. Copy Link shows "Copied" in the toast.

Mark as Read, Mark as Unread, the dot of a row, and Mark All as Read add an undo step. To undo the mark, press Command-Z or choose Edit > Undo.

## Keep An Article

Keep saves the article as a kept link capture. The source of the capture is the title of the feed. To keep an article, use one of these:

- Press K on the article row in Today, or on its paper.
- Select the star button on the row.
- Select Keep in the More menu or the context menu of the row.

A kept article shows in the Kept lens and the Reading lens. Today shows one row for the article and its capture. A highlight or a note on a feed article also keeps the article, because a note needs a capture.

## Refresh

Piper refreshes each feed every 30 minutes, while Piper is open. Piper refreshes up to 4 feeds at the same time. To refresh all feeds now, show the list of a feed, then select the refresh button (a circular arrow) at the top right.

When Piper opens, it refreshes each feed whose next refresh time is past. While these feeds refresh, Today shows a strip under the capture field, with one icon for each feed. An icon shows in color when the refresh of its feed ends. If a refresh fails, the icon is gray with a red ring. Move the pointer over the icon to read the error.

After the last refresh, the strip shows the count of new posts for about 1 second. If a refresh failed, the strip also shows the name of the feed, or the count of failed feeds. Then the strip closes. The refresh button shows the same strip. A feed in the Off mode is not in the strip.

If a feed fails, its list shows a warning icon. Move the pointer over the icon to read the error. Piper tries again after 30 minutes, and again after 30 more minutes. Then the waits are 2 hours, 8 hours, and 24 hours.

## Sites You Read Often

Sites You Read Often is at the end of Sources. It shows the sites of your browser history that have a feed and no subscription. It uses no AI.

1. Piper reads the last 14 days of browser history on this Mac.
2. Piper ranks the sites by visits. A recent visit counts more than an old visit.
3. Piper loads the home page of each site and looks for a feed.

Each site shows Add and Ignore. Ignore hides the site from later scans.

Piper scans when you open Sources and the last scan is older than one day. To scan now, select Scan Again.

The history does not leave your Mac. The scan sends one request to the home page of each site, and more requests to the feeds that the page names.

## Choose The History Sources

Open Settings > Feeds.

- To stop Piper from reading a browser, turn off its switch.
- If a source shows Open Privacy Settings, Piper needs Full Disk Access to read it. Safari needs this access.
- To block a site, add its host to Blocked Sites. Type one host on each line. A block also covers each subdomain.

Piper always blocks private addresses.
