---
title: "Capture Notes"
summary: "Use Today and Notes to save notes and links, capture a selection or a web page, and move, send, or delete a note"
read_when:
  - Saving a note or a link to read later
  - Reading the Today list
  - Capturing a selection from another application
  - Saving a web page from a browser
  - Moving, sending, or deleting notes
  - Organizing notes in folders
---

# Capture Notes

Today is the first tab of the feed paper. It shows the papers on your desk, the recent unread articles of your feeds, and a few posts of sites that you read in your browser. Notes is the second tab. It holds your notes and your saved links in folders. Piper saves each note in a local database. See [Local storage](../concepts/storage.md) for the details.

## Today

Today has these parts, from the top:

| Part | Content |
| --- | --- |
| Header | "Today" and the date. Refresh All Feeds and Mark All as Read are at the right, with the More menu. |
| Capture field | Write a note, or paste a link to save |
| Fetch strip | While Piper refreshes the feeds, one icon for each feed and a count. The strip folds away a short time after the refresh ends. |
| Current Reading | The articles and the saved links that are open on reader papers |
| Incomplete | The notes, the file, the sessions, and the browser pages that are open on reader papers |
| Unread | The unread articles of the last 7 days from each feed that shows in Today, and at most three suggested posts |

Each group shows its newest item first. An item that is open on a paper shows only in Current Reading or Incomplete. When you close its paper, the item leaves the group. Notes that are not open show in the Notes tab, not in Today.

A suggested post is the newest unread post of a site that you read in your browser and do not subscribe to. It stands in Unread by its date, with the icon of the site, "Not subscribed" after the name of the site, and a Subscribe button. Select it to open it on a reader paper. See [Suggested sites](feeds.md#suggested-sites).

The count on the Today tab is the number of rows in Today, without the suggested posts.

An article that you open stays in Unread, marked as read, until you close its paper. To show or hide a feed in Today, see [Read feeds](feeds.md#manage-a-subscription).

To mark every article of Unread as read, press Shift-Command-K or select Mark All as Read in the header. The suggested posts stay unread. Undo shows for 5 seconds.

## Save A Note

1. Press Command-N, or select New Capture in the menu bar icon.
2. Type or paste text into the capture field.
3. Press Return.

New Capture in the More menu and the File menu does the same thing. Each one shows the feed paper and puts the cursor in the capture field. If the feed paper shows a folder of Notes, the cursor goes to the capture field of that folder. Otherwise Piper shows Today.

Shift-Return adds a new line. A note from Today goes to Notes. A note from a folder of Notes goes to that folder. Piper keeps unfinished text in the field until you save it, also across a restart. Escape leaves the field.

New Note (Option-Command-N) asks for a title or a first line in the command palette. It saves the note in the folder that the feed paper shows, or in Notes, and opens the note on a reader paper.

## Save A Link To Read Later

1. Paste a web link alone in the capture field.
2. Press Return.

Piper saves the link as a link note in Notes, and a toast says "Saved". If Piper already has the link, the toast says "Already saved". Two links name the same page when they differ only in tracking parameters, such as `utm_source`, in the fragment, or in `www.`.

For a link to a post on X or Twitter, Piper reads the author and the text of the post, and saves them with the link.

If the link is the address of a feed or the home page of a site, such as `jvns.ca` or `https://rednafi.com/index.xml`, the hint in the field says "Return subscribes". Return opens Add Feed with the address. See [Read feeds](feeds.md#add-a-feed). To save such a link to read later instead, press Option-Return.

## Act On A Row

Move the pointer over a row to show its buttons in place of the time. Control-click a row for its context menu.

| Row | Buttons | Context menu |
| --- | --- | --- |
| A note or a saved link | Move, Send to Agent, and Delete | Open, Edit in New Window, Move, Send to Agent, Copy, and Delete |
| An article | Mark as Read or Mark as Unread, and Favorite or Remove Favorite | Mark as Read or Mark as Unread, Favorite, Hide the feed in Today, Move, Send to Agent, Open in Browser, and Copy Link |
| A suggested post | Subscribe, which always shows, and Ignore | Subscribe and Ignore, then the items of an article |
| A file on disk | Send to Agent | Open, Move, Send to Agent, Show in Finder, and Delete |

These keys act on the selected row while the feed paper has the focus and no text field is active:

| Key | Action |
| --- | --- |
| Up Arrow, Down Arrow | Select the previous or the next row |
| Return | Open the row on a reader paper, or open a folder |
| Space | Open the next unread article, in Today and in the lists of Feeds |
| K | Favorite the selected article, or remove the favorite |
| E | Mark the selected article as read or unread, with Undo |
| B | Open the selected article in the default browser |
| F | Move the selected note, article, or file. See [Move a row](#move-a-row). |
| Delete | Delete the selected note with Undo, unsubscribe from the selected feed, or move the selected file to the Trash |
| Escape | Clear the selection, then go up to the parent folder |

Send to Agent opens a draft session in the default folder, with the text of the note, the link of the article, or the path of the file. See [Work with agents](claude.md#send-a-note).

Delete on a note shows Undo for 5 seconds. Delete is also on the toolbar of a note paper, and in File > Delete Note.

To undo a change, press Command-Z or choose Edit > Undo. The Undo button does the same. To undo older changes, press Command-Z again. To redo a change, press Shift-Command-Z.

Move, Copy, and a save show a short message in a toast at the bottom right corner of the screen. If a change cannot be saved, the toast shows the reason with a warning sign, and your notes stay as they were.

## Move A Row

Move To puts the selected note, article, or file in one place. It opens in the command palette, with one search field for these places:

| Place | Result |
| --- | --- |
| A folder of Notes | Moves a note to the folder. An article or a file cannot move there, and Piper shows an error. |
| A folder on disk | Saves a note or an article as a new Markdown file in the folder. Moves a file into the folder. |
| A Markdown file | Adds a note, or a link to an article, at the end of a Markdown file of the active folder |

1. Select a note, an article, or a file.
2. Press F, select the Move button, or choose File > Move To.
3. Type a part of the name of the place.
4. Press Up Arrow or Down Arrow to choose the place.
5. Press Return.

After Piper saves an article to a folder or a file, it marks the article as read.

## Capture A Selection

Before you start, allow Accessibility access. See [Install Piper](install.md#allow-selection-capture).

1. Select text in another app.
2. Press and release Shift twice, within 0.35 seconds.

To use Control-Option-Space instead, change Shortcut in Settings > Capture. If another app holds Control-Option-Space, Piper reports the conflict.

Piper reads the selection directly. It does not simulate Copy, and it does not change the clipboard or the focus. Piper saves the selection as a note in Notes. A toast says "Saved note". If a folder has skills, the toast also shows a Send button for 6 seconds. See [Send from another app](claude.md#send-from-another-app).

If the app in front shows a web page, such as Safari, Chrome, or Arc, Piper saves the page instead. See [Save a web page](#save-a-web-page).

A secure text field or an empty selection creates no note, and a toast tells you why. If Piper is the app in front, the toast says "Select text in another app first".

## Save A Web Page

Piper finds the web page in front through Accessibility.

1. Open the page in the browser. To keep a passage, select it.
2. Press Shift twice.

Piper saves the page as a link note in Notes, with its title. The text of the note is the selected text, or the text of the whole page when you selected nothing. The toast shows the page, its reading time, and Read Now. Read Now opens the page on a reader paper. If Piper already has the page, the toast says "Already Saved", and the note does not change. The toast does not take the focus, so you can continue to read in the browser.

### Save From Any Browser

Settings > Capture > Copy Bookmarklet copies a bookmarklet. Paste it as the address of a bookmark in any browser. The bookmarklet sends the address, the title, and the selected text of the page to Piper, and Piper saves the page as a link note.

### Read A Page Behind A Login

Piper loads a page in its own web view, and that web view does not have the sign-ins of your browser. For this reason, each save from a browser also keeps the text that it read: the selected text, or else the page text that the browser shows. If the page does not load in Piper, or if it gives much less text, the Reader tab shows the kept text. The kept text has no headings or lists.

## Organize Notes

The Notes tab lists the folders of Notes first, then the notes of the folder with the newest change first. A folder shows the count of the notes in it and in its folders. The header shows the path of the folder. Select a part of the path to go to that folder.

- To create a folder, select New Folder in the More menu or the File menu. The folder goes in the folder that the feed paper shows. Piper keeps an empty folder.
- To create a folder from the capture field, type `# Research` alone and press Return. The list then shows that folder.
- To move a note to a folder, use [Move To](#move-a-row).
- To run a folder skill, type `/` and the skill name. See [Work with agents](claude.md#run-a-skill-from-the-composer).
- To find a note, press Command-P. See [Go to a file](browse.md#go-to-a-file).

## Edit A Note

Select a note, then press Return or click it again, to open it on a reader paper. You edit the note in place on the paper. Piper saves the change shortly after you stop typing. If the note looks like source code, the text uses a monospaced font. The editor does not change quotes or dashes while you type.

A link note opens in the Reader tab. See [Read captures](browse.md#read-captures).

To open the note in a separate editor window, Control-click it and select Edit in New Window. Select Save to keep the change. If you close a changed editor or quit Piper, Piper asks you to Save, Discard, or Cancel. A failed save keeps the draft.

For all shortcuts, see [Keyboard shortcuts](shortcuts.md).
