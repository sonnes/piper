---
title: "Browse And Edit Files"
summary: "Move between the tabs and folders of the feed paper, open items on reader papers, edit files, read saved links and articles, and browse the web"
read_when:
  - Adding or removing a folder, or changing the color of its tab
  - Opening, closing, or moving between papers
  - Moving, resizing, or zooming a paper
  - Searching, reading, or editing a file
  - Reading saved links and articles
  - Opening a web page in a browser paper
---

# Browse And Edit Files

Piper shows your notes, your feeds, and your folders on papers. A paper is a window with round corners and no title bar. The feed paper lists the items. Each item that you open shows on a reader paper of its own.

Piper keeps one or more folders on disk. The folder that you work in is the active folder. Any folder works: Piper needs no index, no frontmatter, and no folder names. See [Wiki files](../concepts/files.md) for the scan rules.

To open the feed paper, press Command-0, or select Feed Paper in the menu bar icon. Command-1 opens it on Today. Command-2 opens it on Notes. Command-3 opens it on Feeds.

## Add A Folder

The default folder is `~/Desktop/Wiki`. Each folder that you add gets a tab on the feed paper.

1. Open the feed paper with Command-0.
2. Select the dashed + Folder tab at the end of the column of tabs.
3. Select one or more folders.
4. Select Add.

The feed paper then shows the tab of the first new folder. Add Folder is also in the More menu of the feed paper and in Settings > General.

Piper keeps the added folders across restarts. To make a folder the active folder, select its tab.

To remove a folder from Piper, Control-click its tab and select Remove Folder. Remove Folder is also in the More menu while the tab of a folder is active, and in Settings > General. The folder on disk does not change. You cannot remove the last folder.

[Go to File](#go-to-a-file) searches the files of the active folder. Before Piper changes the active folder, it saves the open file. If the open file has a conflict, Piper stays in the current folder.

## Find Your Way Around

The feed paper has a column of tabs on its left edge. Each tab looks like a file-folder tab on its side, in its own pastel color. The label reads from bottom to top, and a count follows the name:

| Tab | Color | Count | Content |
| --- | --- | --- | --- |
| Today | Indigo | The rows of Today | The papers on your desk and the recent unread articles. See [Capture notes](capture.md#today). |
| Notes | Emerald | Your notes and saved links | The folders of Notes, then the notes. See [Organize notes](capture.md#organize-notes). |
| Feeds | Sky | The unread articles of the feeds that show in Today | Unread, Favorites, Recently Read, and each subscription. See [Read feeds](feeds.md#browse-your-feeds). |
| Agents | Plum | The sessions that wait for you | Each session, with the newest change first. See [Find a session](claude.md#find-a-session). |
| A folder | Teal, rose, clay, or zinc | The files in the folder | The folders and the files of the folder |

The Agents tab shows only while a session exists. A count over 999 shows as 999+.

The folder tabs come after the fixed tabs, in the order that you added the folders. The label of a folder tab is the name of the folder. Piper scans only the active folder, so the count on another folder tab is the count of its last scan.

Each tab lies under the tab above it. The active tab comes to the front, takes the color of the paper, and joins the paper. A line in the color of the tab stays on its outer edge. If Reduce Motion is off, the active tab slides out from under the paper. The dashed + Folder tab at the end of the column adds a folder.

If the column is taller than the paper, each folder tab shows only the first letter of its folder. Move the pointer over a short tab to see the name of the folder. To show the full names again, make the paper taller.

### Move Between Folders

Each tab shows one folder at a time. A row with a chevron is a folder. Select it to show its rows. A row without a chevron opens on a reader paper.

The header names the folder. In a folder inside a tab, the header shows the path, such as "Notes › Projects". Select a part of the path to show a menu of the folders at that level. Back and Forward at the left of the header move through the folders that you showed. On a narrow paper, the path shows a folder symbol for each part, and then only the name of the folder.

These keys work while the feed paper has the focus and no text field is active:

- To show a tab, press Command and its number, from 1 to 9. The numbers follow the order of the column.
- To open the selected folder, press Return or Right Arrow.
- To go up to the parent folder, press Left Arrow, or press Escape when no row is selected.
- To go back or forward, press Command-[ or Command-].

A hairline parts two rows of a list. The selected row has an indigo fill while the feed paper has the focus, and a gray fill when it does not. Group headers, such as Unread, stay at the top of the list while it scrolls.

The row of a file shows the date of its last change. A folder shows the number of items in it. A folder of a disk folder lists its folders first, then its files. Each file shows its full name, with the extension.

The More menu at the top right has New Capture, New Note, New Folder, Add Folder, Add Feed, Go to File, Refresh, and Settings. On a list of articles, it also has Refresh All Feeds and Mark All as Read. On Recently Read, it has Scan Again. On a disk folder, it has Show in Finder. While the tab of a folder is active, it also has Remove Folder.

New Folder makes a folder in the folder that the feed paper shows: a folder of Notes, or a folder on disk.

### Open An Item On A Paper

Select a row, then click it again or press Return, to open the item on a reader paper. If the session card is in the detached panel, a session opens in that panel. The paper opens to the right of the feed paper, in the first free place of a cascade. Each place of the cascade is 24 points to the right of and lower than the place before it. A new paper has the size of the last paper of its kind that you moved or resized. The kinds are reader papers (articles, saved links, and files), notes, agent sessions, and browser pages. If you moved or resized the paper of an item before, its paper opens in that frame. If the item is already open, Piper brings its paper to the front.

A note, a saved link, an article, a file, a session, and a browser page each open on a paper. One file paper shows all files: a second file replaces the first file on the same paper.

The header of a reader paper names the item at the left. A toolbar at the right holds the actions of the item as symbols. Move the pointer over a symbol to see its name and its key. An article of a site that Piper suggests also has a bar with Subscribe at the bottom. See [Read feeds](feeds.md#suggested-sites).

| Item | Header | Toolbar |
| --- | --- | --- |
| A note | The folder and the time | Delete Note and Put Back |
| A saved link | The site icon, the site, and the time | Show As, Delete Note, and Put Back |
| An article | The site icon, the feed, and the time | Show As, Mark as Read or Mark as Unread, Favorite, and Put Back |
| A file | The folder, the folders of the file, and the file name | Show As, Back, Forward, and Put Back |
| A session | The title of the session and its state | Put Back |
| A browser page | Back, Forward, and the address | Subscribe to Site, Save Page, Open in Default Browser, and Put Back |

Show As lists the views of the item, such as Reader and Web. A saved link or an article in the Web view shows Back, Forward, and the address in its header, and Open in Default Browser in its toolbar. Put Back is the x at the end of each toolbar. The foot of a note paper says "Saved as you type".

The paper with the focus has a deep shadow. Each other reader paper tilts a little, and its content fades. The row of an open item shows a dashed outline and "on the desk" in place of its time. When the paper goes back, the row flashes.

To close a reader paper, press Escape or Command-W, or select Put Back. To move the focus to the next paper, press Command-`. To put each reader paper back in its place of the cascade, press T.

### Move And Resize A Paper

- To move a paper, drag its header. On a note paper, you can also drag its foot.
- To change the size of a paper, drag one of its edges or corners. The pointer changes to a resize pointer at the edge.
- To zoom a paper, double-click its header. The paper fills the screen. Double-click the header again to put the paper back.

A double-click on the header obeys the setting "Double-click a window's title bar to" in System Settings > Desktop & Dock. If the setting is Minimize, the paper goes to the Dock. If the setting is Do Nothing, the paper stays.

A reader paper is at least 420 points wide. The feed paper is at least as wide as the column of tabs and a list. A paper is never larger than the screen.

Piper keeps the frame of the feed paper and the open reader papers across restarts. Each open reader paper comes back in its order, its frame, its view, its web address on a browser paper, and the focus. An item that was deleted while Piper was closed does not open. If you disconnect a display, each paper moves onto a screen that is still connected.

While Piper is active, a strip at the bottom of the screen shows each key that works now on the paper with the focus.

### Change The Color Of A Folder Tab

Each new folder gets the next free color of teal, rose, clay, and zinc. When each of these colors is in use, the colors start again at teal.

1. Select the tab of the folder.
2. Select a swatch in the Tab color row under the title.

Piper keeps the color of each folder.

The feed paper restores its frame, its tab, its folder, the tab colors, and the last file, and the open reader papers restore beside it.

## Read A File

Select a file in the tab of its folder. The file opens on the file paper.

A Markdown file opens in the editor, in a centered column. The page uses the paper, the type, and the colors of the Reader tab. A byline over the text shows the modification date and the reading time. After a save, the byline also shows "Saved". The byline scrolls with the text. If the file has no heading, its title shows under the byline.

An image line, such as `![Figure](assets/figure.png)`, shows the image. The path starts at the folder of the file, or at the vault root when it starts with `/`. An image with an HTTP or HTTPS address loads from the web.

Wiki links use `[[Note]]`, `[[folder/Note|Label]]`, and `[[Note#Heading]]`. Relative Markdown links open from the current file. HTTP, HTTPS, and `mailto` links open in your default app. To follow a link while you edit, Command-click it.

To ask an agent about the open file, press Option-Command-C while its paper has the focus. See [Talk to an agent in a session](claude.md#talk-to-an-agent-in-a-session).

While the file paper has the focus, Command-[ and Command-] go back and forward through the files that you opened. To scan the folder again, press Shift-Command-R, or select Refresh in the More menu. Both also read the Claude skills of each folder again.

## Change Reading Preferences

Open Settings with Command-comma, then select Reading. The preferences change how Piper shows a Markdown file. They do not change the file.

| Preference | Values | Default |
| --- | --- | --- |
| Font | Mono, Serif, Sans | Serif |
| Size | 13 to 24 points | 18 points |
| Paper | Paper, Sepia, Slate | Paper |
| Appearance | System, Light, Dark | System |

Serif is New York, the serif of macOS. Mono is IBM Plex Mono. Paper is the background color of the Reader tab. Reset to Defaults restores the defaults.

## Preview Other Files

Piper opens every file in the vault, not only Markdown.

- HTML, RTF, images, PDFs, and other rich files use the macOS Quick Look preview.
- JSON, plain text, source code, and other text files show as read-only monospaced text.
- Open in Default App opens the file in another app. The folder button reveals the file in Finder.

A file larger than 4 MiB, or a file that is not UTF-8 text, uses the Quick Look preview. Piper cannot edit it, even if it is Markdown.

## View The Source

For a Markdown or HTML file, select Source in the tabs at the bottom of the paper. The choice stays for the next file. Select Preview to go back to the formatted page.

For Markdown, Source is an editor for the raw text of the file, including the frontmatter. Piper saves an edit in Source the same way as an edit in Preview. For HTML, Preview shows the page and Source shows its markup as read-only text. The control is off for a file that has no source text.

## Edit A Markdown File

1. Select a Markdown file.
2. Type in the page.

Piper saves the file 120 ms after you stop typing. The file needs no Save command. Command-S saves at once.

The editor is the editor of [Hubble.md](https://github.com/bholmesdev/hubble.md). Formatting shows as you type:

- Markdown shortcuts work, for example `# ` for a heading, `- ` for a list, and `**` for bold.
- A `/` at the start of a line opens a list of blocks: headings, lists, a to-do list, a quote, a divider, and a table.
- Command-K makes a link from the selected text. Type `[[` to link to another file.
- Command-Z reverses an edit.
- A footnote shows as a small number in the text. Its note shows at the place of `[^label]: text` in the file. To add a footnote, type `[^1]` after a word. Then type `[^1]: ` and the note at the start of a line.

A file with frontmatter shows its keys as properties over the text. You can change a value, change the type of a key, or select Add Property. If the YAML is not valid, the properties show as read-only text.

A save writes the text of the editor. The editor changes some Markdown to one form. For example, `*` bullets become `-`, and `__bold__` becomes `**bold**`. The text, the links, and the frontmatter do not change.

### Highlight And Capture In A File

Select text in a file to show the selection bar. It has Highlight, Capture, Bold, Italic, and Link.

- Highlight writes `==text==` into the file. To remove the highlight, select the text and select Highlight again. A green or pink highlight from an older version stays `<mark class="green">text</mark>` or `<mark class="pink">text</mark>`.
- Capture saves the selection as a new note in Notes. A toast confirms it.

In a read-only Preview, the bar has Capture only.

### When Preview Is Read-Only

Some Markdown has no place in the editor, for example link titles and table alignment. A save from Preview would remove it. For such a file, Preview is read-only, and a bar over the page names the syntax. To edit the file, select Edit in Source.

### When The File Changes On Disk

An agent or another app can write a file while it is open in Piper.

- If you have no edits that are not saved, the page shows the new text.
- If you have such edits, Piper stops saving the file, and a bar shows over the page. If a Claude session of Piper wrote the file, the bar says so.

In the bar, select one of these:

- Reload shows the text on disk and removes your edits.
- Keep Mine writes your text over the change on disk.

Piper does not change the folder or quit while a file has this bar. It shows the file, so you can choose.

## Find Text In A File

1. Press Command-F.
2. Type the text.
3. Press Return for the next match.

The find bar also replaces text. Press Escape to close it. Command-F also finds text on a web page in the Web view or a browser paper.

## Go To A File

1. Press Command-P, or select Go > Go to File.
2. Type a part of a name, a title, or a word of the text.
3. Use Up and Down to select a row, then press Return.

Go to File searches the text of your notes and articles, the files of the active folder, and the folders of each tab. With an empty field, it lists the files that you opened last, the folders, and New Browser. A note or an article opens on a reader paper. A file opens on the file paper. A folder shows on the feed paper.

## Use The Command Palette

1. Press Shift-Command-P, or select Go > Command Palette.
2. Type a part of a file name or a command.
3. Use Up and Down to select a row, then press Return.

The palette lists the files of the active folder and the commands. With an empty field, it lists the files that you opened last. With 3 characters or more, it also lists lines in files that hold the text. Type `/` to list only commands, such as Refresh and Add Feed. The palette lists a command only when the menu enables it. For example, Mark All as Read shows only while a list of articles shows. The commands that you ran last show first. Press Escape to close the palette.

## Add An Image Or An HTML File

To add an image, paste it or drag it into the page. Piper saves the image in a folder next to the note, `<note name>.assets`, and adds a link to it.

To show an HTML file of the folder in a note, add a line like this:

```html
<iframe src="./chart.html"></iframe>
```

The page shows the HTML file in a frame. Piper reloads the frame when the file changes. The frame cannot read or change other files, and its links do not open.

## Read Captures

A saved link opens in the tab that you last chose for its site, Reader or Web. A link from a new site opens in the Reader tab. The tabs at the bottom of the paper show Reader, Web, and Editor for a saved link, and Reader and Web for an article. Editor shows the text of the note, and you can change it. Its agent session, if it has one, shows in the session card.

The Reader tab shows the article as clean text, with the site, the title, and the reading time. It keeps the images with their captions, the videos, the code blocks, and the tables of the page. A YouTube, Vimeo, Loom, or Wistia video shows as its still image. Select it to watch the video in your browser. The Web tab shows the original page. If Piper cannot find the article text, select Show Web Page.

While the article loads, the Reader tab shows the site, the title when Piper knows it, and gray lines in the place of the text. If the page takes more than five seconds, a line says that the page is slow. When the text arrives, it moves into place. If Reduce Motion is on in the Accessibility settings of macOS, nothing moves.

In the Reader tab, Up Arrow and Down Arrow scroll the article. Page Up and Page Down scroll one screen.

### Capture In The Reader Tab

Select text in the article to show the selection bar. Select Capture to save the selection as a new note in Notes. Escape closes the bar.

### Use The Web Tab

The header of a paper in the Web tab shows Back, Forward, and the address of the page. Select the address to type another address. The toolbar has Open in Default Browser. If a page fails to load, select Try Again.

Piper loads HTTP and HTTPS pages only. A page needs a network connection.

## Browse The Web

A browser paper shows one web page with no saved link or article behind it.

1. Choose File > New Browser, or select New Browser in Go to File.
2. Type an address or a search, then press Return. A search goes to Google.

Open Location (Command-L) puts the cursor in the address of the browser paper with the focus, or opens a new browser paper. Command-R reloads the page, and Command-period stops the load. Command-equals and Command-minus zoom the page, and Option-Command-0 shows its actual size.

The toolbar of a browser paper has these actions:

- Subscribe to Site opens Add Feed with the address of the page. If you already have a feed of the site, the button says Subscribed. See [Read feeds](feeds.md#add-a-feed).
- Save Page (Shift-Command-S) saves the page as a link note in Notes, with the text of the page.
- Open in Default Browser opens the page in your browser.

An open browser paper shows in the Incomplete group of Today.

For all shortcuts, see [Keyboard shortcuts](shortcuts.md).
