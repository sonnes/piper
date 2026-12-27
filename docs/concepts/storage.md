---
title: "Local Storage"
summary: "Where Piper keeps notes, feeds, sessions, and preferences, and the limits of each store"
read_when:
  - Locating local data
  - Backing up Piper
  - Changing persistence, preferences, or undo behavior
---

# Local Storage

Piper keeps notes, feeds, cached pages, and agent sessions in one SQLite database, and preferences in UserDefaults. Wiki files stay in their folder. Piper never copies them into the database.

## The Database

The database is `~/Library/Application Support/Piper/piper.sqlite`. Settings > General > Local Data > Show in Finder opens its folder.

The database uses the WAL journal mode and foreign keys. If the database is locked, a write waits 3 seconds. Then the write fails, the toast shows the reason, and the notes stay as they were.

It has these tables:

| Table | Content |
| --- | --- |
| `feeds` | Each subscription and each suggested feed: the feed address as its id, the title, the home page, the OPML folder, the mode (`on`, `off`, or `suggested`), the ETag and Last-Modified values, the count of failures in a row, the time of the next refresh, and the last error |
| `articles` | Each article of a feed: the feed, the unique id of the item, the title, the summary, the HTML and the plain text of the content, the link, the image, the authors, the attachments, and the dates |
| `statuses` | The state of each article, `unread`, `read`, or `fav`, and the time it arrived |
| `suggestions` | The sites of the history scan: the host, the feed, the title, the visits of the last 7 days, the score, the ignore mark, the time of the last look for feeds, and the number of feeds |
| `read_pages` | The pages of Recently Read: the host and path of the page, the feed, the article if the page is one, the title, and the time of the last visit |
| `notes` | Each note and saved link |
| `pages` | The text of each web page that a save from a browser read |
| `sessions` | Each agent session |
| `search` | A full-text index of the titles and the text of the notes and the articles, for Go to File. The articles of a suggested feed are not in it. |
| `meta` | The schema version, the time of the migration from older databases, and the empty folders of Notes |

### Notes

Each row of `notes` has these columns:

| Column | Content |
| --- | --- |
| `id` | A UUID |
| `folder` | The folder of the note: `Notes`, or a path under it, such as `Notes/Projects` |
| `title` | The title of a saved link, or no value. A note without a title uses its first line. |
| `body` | The note text. For a saved link, the text that Piper read from the page or the selection. |
| `url` | The link of a saved link, in the form that Piper compares. A plain note has no value. |
| `source` | The site or the author of a saved link, or no value |
| `content_html` | The HTML of an embedded post, such as a post on X, or no value |
| `created_at`, `modified_at` | The creation and modification times, in seconds since 1970 |

Two saved links with the same `url` are one note. A save of a link that Piper has returns the existing note and does not change it.

A new folder of Notes that holds no note yet stays in `meta`, so it shows after a restart.

### Feeds And Articles

Piper removes a read article 30 days after it arrived. A favorite article stays, and so does an article that is open on a reader paper. Piper keeps the status row of a removed article for 90 days, so the article does not come back as unread. The prune runs at launch and at most once an hour after a refresh.

A scan of the browser history replaces the suggestions, but the ignored rows stay. The feed of a suggested site is a row of `feeds` with the mode `suggested`, and its articles are in `articles`. Subscribe changes the mode to `on`. Piper removes the feed and its articles when you ignore the site, when the site has no visit in the last 7 days, or when you turn Use Browser History off. A feed with a favorite article stays.

A scan also replaces the rows of `read_pages`. Piper keeps a page for 7 days after its last visit, and removes the pages of a feed with the feed. It copies no other part of the browser history. An ignored or blocked site has no row in `read_pages`.

The schema version is 3.

The folder `~/Library/Application Support/Piper/Favicons` holds the icon of each site, in one file for each host. Piper fetches an icon only when the folder has no file for the host. To fetch the icons again, delete the folder.

### Page Text

The `pages` table keeps the text of each web page that a save from a browser read. Each row has the `url` in the form that Piper compares, the `text`, and a `saved_at` time. A new save of the page replaces its row. The Reader tab uses this text when Piper cannot load the page, or when the page gives much less text. A save keeps at most 400,000 characters.

At launch, Piper removes the row of each page that no note and no article holds.

### Undo

Piper keeps the undo steps in memory, and a restart clears them. Each undo step holds only the notes, the articles, or the feeds that its change touched. Undo saves the old values to the database. Redo applies the change again.

Undo covers a new, changed, moved, or deleted note, a read mark or a favorite that you chose, Mark All as Read, Hide in Today, Rename Feed, Unsubscribe, and Subscribe and Ignore on a suggested site. The read mark that an open sets has no undo step. Undo does not change sessions.

## Agent Sessions

Each row of `sessions` has an `id`, the `folder`, the `agent_id`, the `resume_id`, the `state`, the `unread` mark, an `updated_at` time, and a JSON `data` value with these fields:

| Field | Content |
| --- | --- |
| `folder` | The absolute path of the folder |
| `command` | The skill of the first turn, if a skill started the session |
| `agentID` | `claude-code`, or the id of an ACP agent in `acpAgents`. A row with no value is a Claude Code session. |
| `model`, `mode` | The model and the mode that you chose in the composer, if you chose one |
| `claudeSessionID` | The session id that `claude --resume`, `session/load`, or `session/resume` takes. The key keeps this name for every agent, so older rows still resume. |
| `slashCommands` | The commands that the agent reported |
| `state` | `waiting`, `running`, `needsYou`, `idle`, or `failed` |
| `createdAt`, `updatedAt` | The start time and the time of the last change |
| `unread` | True when a turn ended after you last looked at the session |
| `blocks` | The transcript: messages, tool calls, cards, and turn results |

Piper writes a row at each change of state. Text and tool calls wait 250 milliseconds, so a fast stream writes less often. Piper keeps the 500 most recently changed rows, and any session that is open on a reader paper. A session that was in a turn when Piper quit changes to `idle`, with the result "Piper quit before the turn finished."

Claude Code keeps its own copy of each conversation in `~/.claude`. Piper uses that copy only through `--resume`. An ACP agent keeps its own copy too, and Piper uses it only through `session/load` or `session/resume`.

### Allow Rules

Always in <folder> on a permission card adds a rule to `permissions.allow` in `.claude/settings.local.json` in that folder. Piper creates the file if it does not exist. The other keys of the file stay the same. Claude Code reads this file with `.claude/settings.json`. If the folder is a Git repository, add the file to `.gitignore` to keep your rules out of commits.

## Older Databases

An older Piper kept notes in `notes.sqlite` and feeds in `Feeds.sqlite`, in the same folder. If `piper.sqlite` has no migration time and an older file exists, Piper copies the older data into `piper.sqlite` at launch:

- The feeds, the articles with their read marks, and the suggestions.
- Each note without a parent. The section of a note becomes its folder. A link capture becomes a saved link.
- The page texts and the sessions. The hidden sessions of the reader margin stay behind.

Piper opens the older files read-only and does not change or remove them. Highlights, questions, the clipboard history, and the done state of a note stay behind.

## Drafts

The capture field text is a preference, so it survives a restart. Piper saves an edit of a note on a paper shortly after you stop typing. An edit in a separate editor window stays in memory until you save or discard it. If you quit with a changed note, Piper asks what to do. Piper saves an edit to a Markdown file 120 ms after the edit. A conflict with a change on disk stops the quit until you choose Reload or Keep Mine.

## Preferences

UserDefaults holds these keys:

| Key | Content |
| --- | --- |
| `wikiPath` | The active folder |
| `wikiPaths` | The folders that Piper keeps, in the order of their tabs on the feed paper |
| `captureShortcut` | `Shift, Shift` or `Control-Option-Space` |
| `composerDraft` | The unsaved text of the capture field |
| `showsFileSource` | True while the file paper shows the Source view of a file |
| `wikiReaderTheme`, `wikiReaderFont`, `wikiReaderSize`, `wikiReaderAppearance` | Reading preferences |
| `paletteRecents` | The commands that you ran last in the command palette |
| `usesBrowserHistory` | False while Use Browser History is off |
| `blockedSites`, `blockedAdultSitesAdded` | The sites that the history scan never reads, and a mark that the list has the default adult sites, so a site that you remove stays removed |
| `claudePath`, `claudeModel`, `claudePermissionMode` | The `claude` command that you chose, and the default model and permissions of Claude Code |
| `acpAgents` | The ACP agents in Settings > AI, as JSON: the id, the kind (`acp`), the name, the command, and the arguments. An entry with no kind is an ACP agent. |
| `sessionAgent` | The agent of a new session |
| `agentDisabledFolders`, `agentLastFolder`, `agentDefaultSkills` | The folders whose skills are off, the default folder, and the default skills of each folder |
| `sessionPresentation`, `sessionCardHeight` | The pill, the card, or the detached panel, and the height of the card |
| `articleSiteTabs` | The tab, Reader or Web, that each site opens in |
| `paperDeskState` | The tab and the folder of the feed paper, the tab color and the last file count of each disk folder, and the open file |
| `openPapers` | The reader papers that are open on the desk, in the order they opened, with the frame, the view, the unread mark, and the browser address of each paper, and which paper had the focus |
| `readerFrames` | The frame of the feed paper, and the frame of each reader paper that you moved or resized, by its item. Piper keeps the 200 newest frames of reader papers. It also keeps the last size of each kind of paper, for the next new paper of that kind. |
| `NSWindow Frame PiperSessionPanel` | The frame of the detached session card |

## Back Up Piper

1. Quit Piper.
2. Copy `~/Library/Application Support/Piper`.
3. If you want the preferences, copy `~/Library/Preferences/com.piper.plist`.
