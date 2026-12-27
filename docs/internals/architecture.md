---
title: "Architecture"
summary: "Modules, window ownership, the node model of the feed paper, and the flow between notes, feeds, and the vault"
read_when:
  - Changing window behavior
  - Deciding which module new code belongs in
  - Tracing note persistence, file saves, feed refresh, Today, or the history scan
---

# Architecture

Piper is a Swift package. Model code lives in modules under `Sources/Modules`. The `Piper` application target sits above them and holds the windows and views. AppKit owns the windows. SwiftUI draws most of their content. The rules for new code are in [Coding guidelines](coding-guidelines.md).

```mermaid
flowchart LR
    CS[CaptureService] --> N[NotesStore]
    CF[Capture field] --> N
    N --> DB[(PiperDatabase)]
    F[FeedStore] --> DB
    R[SessionRunner] --> DB
    N --> DS[DatabaseSource]
    F --> DS
    R --> DS
    V[Vault scan and watcher] --> L[Library] --> KS[DiskSource]
    DS --> NR[NodeRouter]
    KS --> NR
    NR --> FP[FolderPaperView]
    FP --> PD[PaperDesk] --> RP[Reader papers]
    L --> FE[FileEditor] --> ED[Editor page] --> FE --> V
```

## Modules

| Module | Responsibility | Depends on |
| --- | --- | --- |
| `CSQLite` | System SQLite, through `pkg-config` | nothing |
| `PiperCore` | `PiperError`, the frontmatter parser, `Site`, `URL.isWeb`, `BrowserAddress`, `BrowserHistory`, and `DataFolder` | Yams |
| `PiperDatabase` | `PiperDatabase`, the one SQLite store of feeds, articles, statuses, suggestions, read pages, notes, pages, sessions, full-text search, and metadata. Its records, its prune, and `PiperMigration` from the older databases. | `CSQLite` |
| `Notes` | `Note`, `NotesStore`, `NoteEditSession`, `CaptureLinks`, `CaptureText`, `Clipboard`, `ArticleMarkdown`, and `ReadingTime` | `PiperCore`, `PiperDatabase` |
| `Vault` | One folder: scan, read, write, and watch | `PiperCore`, Yams |
| `Agents` | `SessionRunner`, `AgentSession`, `AgentConnection` with `ClaudeCodeConnection` and `StdioAgentConnection`, the `ACP` types, `AgentProbe`, `SessionEvent`, `FolderSkill`, `SlashCommand`, `PermissionRule`, and the `SessionStorage` protocol | `PiperCore` |
| `History` | `BrowserCatalog`, `HistoryReader`, `DatabaseCopy`, `HistoryDigest`, `Decay`, and `BlockedSites` | `PiperCore`, `CSQLite` |
| `Feeds` | The RSParser port of NetNewsWire, `FeedStore`, `FeedFetch`, `FeedFetchLimiter`, `FetchRound`, `FeedDiscovery`, `FeedStats`, `PageMatcher`, `FaviconStore`, and `OPMLImport` | `PiperCore`, `PiperDatabase` |
| `Piper` | Windows, views, and app state | All modules and Yams |

`PiperCore` and `PiperDatabase` have no dependency on another Piper module. `PiperCore` holds the rules that several modules share: the site of a link (`Site.key` is the host in lowercase without `www.`), the web link test, the address of a browser page, and the data folder. In the application target, every copy calls `Messages.copy(_:)`, which calls `Clipboard.copy` and shows "Copied" or reports the failure. Piper reads the pasteboard only for Send Clipboard.

Each module has a test target with the same name and a `Tests` suffix. `PiperTests` tests the application target.

## App State

`AppModel` holds the stores of the modules and the state that the papers share. `AppDelegate` makes one `AppModel`. At init, `AppModel` runs `PiperMigration.migrateIfNeeded`, opens `PiperDatabase` once, reads `OpenPapers` so open articles and sessions are kept during `PiperDatabase.prune`, and gives the database to `NotesStore`, `FeedStore`, and the `DatabaseSessionStorage` of `AgentSettings`. `AppModel` also holds two parts:

- `Library` holds the folder list, the active folder, the scan, the watcher, and the scan error.
- `FileEditor` holds the open file of the file paper, its Back and Forward history, its editor sessions, the editor page, pasted images, and its links.

A view or a controller takes the part that it uses. `AppModel` takes one `UserDefaults` and gives it to each part, so a test can give its own suite.

### Messages and Errors

A store in a module throws its errors and returns what it made. For example, `NotesStore.add` returns the new `Note`, and `NotesStore.saveLink` returns the note and whether it is new. A store has no status text. The caller in the application target picks the words.

`Messages` in `AppModel` is the one channel for the messages of the app. `show(_:undo:)` shows a line, with an optional Undo button. `show(_:action:)` shows a line with another button, such as Send to <folder>. `showCapture(_:)` shows the line of a new capture with the key of Today. `report(_:)` shows an error. `AppDelegate` sets `Messages.present` to the toast. A message that comes before the toast waits, and it shows in order when `present` is set. A test reads `Messages.last`.

Some errors happen where no caller waits:

- `AppModel` reports an error of the migration or of the database open at launch. Without a database, the stores stay empty.
- `NotesStore` and `FeedStore` take a `report` closure. Their reloads and their timers report each database error through it. A failed feed read then gives an empty value.
- `SessionRunner` reports a storage error through the closure that `AgentSettings` gives it.
- `WebPageBridge` runs each call on the editor page and the reader page with a completion handler that reports a JavaScript exception. It also reports a message from a page that does not decode. Each page posts an `error` message for each uncaught error and unhandled rejection, once per page load, and ignores "ResizeObserver loop" messages. `EditorPage.flush` throws, and `FileEditor.flushEditor` reports the error.

`SiteScan` shows no message, because it runs each hour. It keeps the reason of a failed scan in `SiteScan.state`, and Recently Read shows it.

## Windows

Each window is created when it first shows. These types own the windows:

| Window | Owner |
| --- | --- |
| Feed paper, reader papers, and the detached session panel | `PaperDesk`, with `FeedPaperController`, one `ReaderPaperController` for each reader paper, and `SessionPanelController` |
| Settings | `SettingsWindowController`, which `CommandRunner` owns |
| Command palette | `CommandPaletteController`, which `CommandRunner` owns |
| Note editor windows | `CommandRunner`, one for each note |
| Toast | `Toast`, which `AppDelegate` owns. `Messages` and `ReadingToast` show their content in it. |

The feed paper is the main window. Piper shows it at launch, and `PaperDesk.show()` shows it with the open reader papers. `PaperDesk.newCapture()` shows the feed paper and calls `FeedPaperModel.newCapture()`, which shows Today unless the current folder takes captures, and puts the cursor in the capture field through `composerRequest`. File > New Capture (Command-N), New Capture in the More menu, and New Capture in the menu bar item call it. Closing every window leaves the app running in the menu bar.

### Commands

`Command` in `Command.swift` is the table of the app actions. Each case has a title, an optional `CommandKey`, and the menu that holds it. `AppDelegate` builds the main menu and the menu of the menu bar item from `Command.Menu.groups` and `Command.statusMenu`. The command palette lists each command where `isInPalette` is true and `isEnabled(in:)` is true. The menus use the same `isEnabled(in:)` check with the same `Command.Context`, so the palette and the menus offer the same commands. The More menu of the feed paper shows commands from the same table.

`CommandRunner` in `CommandRunner.swift` runs each command through `perform(_:)`: from a menu item, from the palette, from the Send Clipboard hotkey, and from the More menu. A command with a `standardAction`, such as Copy, goes to the responder chain. `AppDelegate` makes the runner at launch and gives it to `PaperDesk.commands`, so a view reaches it through the `paperDesk` environment value. `CommandRunner.editNote(_:)` opens a note editor window.

`CommandKey` gives the glyph of a key, such as ⇧⌘K, and its name, such as Shift-Command-K. Views that show a key read it from the table, for example the session pill and the toast. A test makes sure that no two commands share a key.

`CaptureShortcut` is the capture shortcut that Settings sets: Shift twice or Control-Option-Space. An unknown stored value reads as Shift twice.

### Papers

`PaperDesk` owns the feed paper and the reader papers. `AppDelegate` makes the desk at launch, before the first scan. A paper is a `PaperWindow`: a titled window with a full-size content view, a transparent title bar, and no title bar buttons. Its background is clear, and the content clips to a rounded rectangle of 20 points. The window is larger than its paper by `PaperWindow.Metrics.shadowMargin`, and the paper draws its own shadow in that margin. The system shadow is off. A drag on the background or on the header moves the paper. `WindowDragArea` starts the drag. On a paper, its double click calls `PaperWindow.titleBarDoubleClick()`, which reads `AppleActionOnDoubleClick` through `TitleBarDoubleClick` and zooms, minimizes, or does nothing. `PaperWindow.zoom(_:)` fills the visible frame of the screen, less `screenInset`, and a second zoom restores the frame before it.

The system resize edges of the window lie at the outer edge of the shadow margin, away from the paper. So `PaperWindow` puts a `PaperResizeView` over the content, in the frame view of the window. The view takes a click only in a band on each edge of the paper. The band outside the paper has a fill at an alpha of 1/255, because the window server sends no click to a clear pixel. Each part of the band sets the resize pointer of macOS. `PaperResize.frame(from:edges:delta:minimum:screen:)` gives the new frame, which keeps the minimum size and stays inside the visible frame of the screen.

`PaperWindow.cancelOperation` calls its `escape` closure, so Escape reaches the paper after the views in it.

### The Feed Paper

`FeedPaperController` owns the feed paper. `FeedPaperView` draws the column of tabs on the left edge and `FolderPaperView` on the sheet. `FeedPaperModel` holds the state of the paper:

- `PaperDeskState` holds the tab, the current folder, the `TabColor` and the last file count of each disk folder, and the open file. Each change saves it to `paperDeskState` in the preferences. A key that is missing or that this version cannot read takes its default, and the other keys stay.
- `history` is a `FolderHistory`: the stack of folders for Back and Forward.
- `selectedNode` is the selected row. `FeedPaperModel` keeps the selected row of each folder that it leaves, so Back, Forward, and Up return to it.
- `router` is the `NodeRouter`, and `today` is the `TodayModel`.

`PaperTab.column(folders:showsAgents:)` gives the tabs. The fixed tabs come first: Today, Notes, Feeds, and Agents. Agents shows only while a session exists. Then each folder of `Library.wikiPaths` has a `.folder(path)` tab, in the order of the list. `PaperTab.rootNode` is the root folder of a tab. `FeedPaperModel.assignColors()` runs when the folder list changes. It calls `PaperDeskState.assignColors(to:)`, which gives a new folder the first free color of `TabColor.folderOrder` and forgets the colors of removed folders.

`choose(_:)` shows the root folder of a tab, `openFolder(_:)` pushes a folder onto `history`, and `goBack()`, `goForward()`, and `goUp()` move through it. A disk folder of a folder that is not active calls `Library.changeWiki(to:)`, because Piper scans one folder at a time. `FeedPaperModel.state` reads a folder tab as the tab of the active folder. `LibraryDelegate` is the one channel out of `Library`: `FileEditor` saves its edits before the change, closes the old file, and follows each scan. `FeedPaperModel.recordFileCount()` saves the file count of the active folder after each scan, so the other folder tabs show the count of their last scan.

`PaperTabs` draws the column as file-folder tabs. `FolderTabShape` is the outline of a tab. The feed paper draws the column twice: the tabs that are not active lie under the sheet, and the active tab lies over it, so it joins the paper. `TabColumn` measures the labels and the dashed + Folder tab. When the column is taller than the paper, the folder tabs show one letter. The rule reads the height of the paper as it shows, so a resize changes the tabs at once.

### Nodes

The feed paper shows every list through one model. A `Node` is one row: a folder, or a file with a `FileKind` (an article, a note, a session, a file on disk, a browser page, or a web page that opens on a new browser paper). A `NodeID` names a node: `.virtual(path)` for a row from the database, such as `today`, `notes/Projects`, `feeds/recent`, `feeds/<feed address>`, or `note/<id>`, and `.disk(root:relative:)` for a file or a folder on disk. A node can carry a section, and `FolderPaperView` groups a run of nodes with the same section under one header. A node with a `NodeSite` shows the icon of its site, and offers Subscribe and Ignore while the site is suggested.

Two types conform to `NodeSource`, and `NodeRouter` sends each `NodeID` to one of them:

- `DatabaseSource` lists the virtual folders from `NotesStore`, `FeedStore`, and `SessionRunner`. Today is `todayChildren()`: the open papers of `DeskMarks.open` as Current Reading (articles and saved links) and Incomplete (notes, the file, sessions, and browser pages), then the unread articles of the last 7 days of each feed that is On, in the section Unread. Unread also has the posts of `FeedStore.suggestedPosts`, at most `todaySuggestionLimit`, in the same order by date. An article that is open shows only in Current Reading. `todayCount()` counts the same rows without the suggested posts, and builds no rows of the articles. Notes lists the folders of `Note.folder` under `Notes`, with the empty folders in `meta`, then the notes. Feeds lists Unread, Favorites, Recently Read, and each subscription with its `FeedStats`. `recentChildren()` lists the pages of `FeedStore.readPages` by day for Recently Read. A page with an article is an article node, and each other page is a `.page` node. Unread groups its articles with `DayGroup`. Agents lists every session.
- `DiskSource` lists the folders and the files of a disk folder. For the active folder, it reads `Library.files` and `Library.folders`. For another folder, it reads the disk.

`supportsCapture(in:)` is true for Today and the folders of Notes, and `FolderPaperView` shows the capture field only there. `FeedPaperModel.captureNoteFolder` is the folder of a new note: the folder of Notes that shows, or `Notes`.

`DeskMarks` holds what the rows show about the papers on the desk: the open items, the articles that stay unread in their lists until their paper closes (`keptUnread`), the path of the file on the file paper, and the last flash.

### Rows And Verbs

`FolderPaperView` draws the header, the capture field, the `FetchStrip` on Today and Feeds, and the list. The header picks a `FolderHeaderTier` by its width: the full header, compact actions, a folder symbol for each part of the path, the title only, or nothing. `PaperRow` draws one row: the mark, the title, the time from `RowTime`, and the buttons of the row in place of the time. It combines the mark, the text, and the time into one accessibility element, and keeps each action a separate button. `FolderPaperView.hasHoverActions(_:)` tells whether a row draws buttons. A `RowOffer` is an action for the site of a row, Subscribe or Ignore. A row of Today pins Subscribe, so it shows without the pointer. `RecentNotice` gives the text and the button of Recently Read when it has no rows.

`TodayModel` holds the verbs that act on a `TodayItem`, a note or an article: `toggleRead`, `toggleFavorite`, `file(_:to:)`, `ask`, `copy`, `delete`, `hideInToday`, `setFeedInToday`, `renameFeed`, and `unsubscribe`. `subscribe(toSuggested:)` and `ignore(suggested:)` act on a suggested feed. `FeedPaperModel.subscribe(toSuggested:)` opens the Add Feed prompt in place of the first one when the site has several feeds. Each verb puts its changes in one undo group. `offerUndo(_:)` shows Undo on the feed paper for `TodayModel.undoSeconds`, or in the toast while the feed paper is behind. `FileTarget` lists the places of Move To: the folders of Notes, the disk folders, and the Markdown files of the active folder. Move To runs in the command palette and calls `file(_:to:)` for a note or an article. For a file on disk, `CommandRunner` moves the file.

### Reader Papers

`PaperDesk.open(_:)` is the one way to open a paper. A `PaperItem` names the item: a note, an article, the file, a session, a new session in a folder, or a browser page. A view finds the desk in the SwiftUI environment, as `paperDesk`. A model gets one `open(PaperItem)` function in its `init`, from `AppModel.papers`. This `PaperOpener` exists before the desk, and `PaperDesk` sets its handler. `ArticleActions`, `AgentSettings`, `Send`, and `FileEditor` open papers this way. `AgentSettings.openDraft(text:folder:)` is the one way to open a draft session. Send to Agent and Send use it.

When the reader keeps the session card in the detached panel, `open(.session(id))` selects the session and shows the panel in place of a paper.

If a paper of the item is open, the desk brings it to the front. If not, `PaperDesk.frame(size:feed:screen:open:)` places a new `ReaderPaperController`. The first place is 24 points to the right of the feed paper, with its top at the top of the feed paper. Each next place of the cascade is 24 points to the right and down. A new paper takes the first place that no open paper has. After six places, the cascade starts again. The paper stays 24 points inside the screen. `PaperKind` picks the default size of a new paper: reader, note, session, or browser.

`EditorPage` holds one web view, so one file paper exists. A second file replaces the first file on the same paper. When the file paper closes, the desk flushes the editor, so the last edit saves. Each change of the open file of `FileEditor` calls `FileEditor.documentChanged`, which `PaperDesk` sets. The desk then updates `DeskMarks.openFile` and `PaperDeskState.selectedFile`, which the first scan opens at the next launch.

`ReaderPaper` draws a header with the actions of the item, and `NoteDetail`, `FeedArticleDetail`, `FilePaperContent`, `SessionPane`, or `BrowserView` under it. `ViewerRegistry` lists the views of each `FileKind`, such as Reader, Web, and Editor for a saved link, and keeps the view that the reader chose for each paper. The Show As menu of the header and the `TabIsland` at the bottom of the paper set it. `ArticleTabs` keeps the Reader or Web tab of each article, and the last tab of each site.

`ReaderPaperViewController` holds two hosting views: the content, and an overlay pinned to the bottom right corner. The overlay holds `SessionOverlay` only while the paper has the keyboard focus. The overlay takes the intrinsic size of `SessionPill` or `SessionCard`, so a click outside it reaches the content. `PaperLayout` shares the paper width between the card and the tabs. On a narrow paper, the card fits the width and sits above the tabs. An article of a suggested site has a Subscribe bar at the foot of its paper. `PaperLayout.footHeight` holds the height of the bar, so the pill and the card sit above it.

`AppModel.sessionPresentation` is the pill, the card, or the detached panel, and preferences keep it. `SessionCard` hosts `SessionPane`, and `SessionTarget` picks its folder, its session, and the item on the screen. `SessionPanelController` shows the same card in a non-activating `NSPanel` on every Space. `PaperDesk` owns the panel, and it shows or dismisses the panel when the presentation changes.

`PaperWindow.focusChanged` is the one report of the focus. It runs when a paper becomes key or stops being key, and in QA mode when a paper comes to the front. When a reader paper takes the focus, the desk sets `AppModel.actionTarget` from its item and shows the session card on that paper only.

`PaperDesk.cycle()` moves the focus to the next visible paper, for Next Paper (Command-`). `PaperDesk.tidy()` moves each reader paper back to its place of the cascade.

`PaperFrames` keeps the frame of each reader paper by its `PaperItem`, with the newest 200 frames, and the last size of each `PaperKind`. It keeps the frame of the feed paper apart from them, so the limit never removes it. `OpenPapers` keeps the reader papers that are open on the desk under `openPapers` in preferences: each paper in the order it opened, its target `paperFrame`, its active viewer, its `keptUnread` mark, its current browser address, and the index of `lastFocusedReader`. App deactivation does not clear `lastFocusedReader`; only focusing the feed paper or closing all reader papers clears it. On the first `PaperDesk.show()`, the desk restores each open paper whose item still exists (`FileEditor.restoreFile` loads the open file at once before the background scan finishes), clamps its frame to the connected screens, restores its viewer and focus without the rise animation, and prunes any skipped entries. `AppDelegate` calls `PaperDesk.willTerminate()` on quit and on `SIGTERM` so window teardown does not clear the saved list. `PaperPlacement.clamp(_:to:minimum:)` moves a frame onto the screen that holds the most of it, or onto the first screen, and shrinks it to that screen. On `NSApplication.didChangeScreenParametersNotification`, the desk calls `PaperWindow.keepOnScreen()` on each paper.

### Paper Keys

Each paper has a key table: an array of `PaperKey`. A paper key has a `CommandKey`, a title, an `isOn` closure, and a `run` closure. `FeedPaperController.keys` and `ReaderPaperController.keys` build the table each time that a key comes, so each `isOn` reads the current state. `PaperWindow` gets the table from its `keys` closure.

The keys travel through the AppKit responder chain:

- A plain key goes first to the view with the focus. A key that no view takes comes to `PaperWindow.keyDown`.
- A key with Command comes first to `PaperWindow.performKeyEquivalent`, before the menus.
- The window runs the first key of the table that matches and is on. While `PaperWindow.editsText` is true, only a key with `inText` runs. `editsText` is true while a text view, a web page, or a sheet has the focus.
- Escape that no view takes comes to `PaperWindow.cancelOperation`, which runs the Escape key of the table.

The feed paper table holds the keys of the list, which `FolderPaperView` sets in `FeedPaperModel.listKeys`, then T for `PaperKey.tidy`, then Command and the number of each tab. The list keys move the selection, open a row or a folder, go up, open the next unread article, delete, Move To, and the article keys of `PaperKey.articleKeys`: K, E, and B.

The reader paper table scrolls the Reader tab with the arrows and Page Up and Page Down through `window.piper.scroll` and `window.piper.page`, or scrolls the native scroll view of the paper. It takes K, E, and B from `PaperKey.articleKeys`, F for Move To, Escape to close the paper, and T. While the reader page has the focus, the page reads its own keys. It sends each letter that it does not use in a `key` message, and `PaperWindow.perform` runs the letter from the table.

`Array.step(from:by:)` moves a cursor by an arrow key in each list.

`HintStrip` is a non-activating panel at the bottom of the screen. `Hint.hints` makes one hint for each title of the keys that are on in the table of the focused window. The strip adds New Capture on the feed paper and Next Paper while a reader paper is open.

## Capture

`CaptureService` detects double Shift with `NSEvent` monitors. Control-Option-Space is a registered system hotkey, so the source app does not receive the keystroke. Without Accessibility access, `CaptureService` checks the access every 4 seconds, and it stops when Piper has the access. The user can take the access away later, so `CaptureService.start()` checks again when Piper becomes active, when Settings shows, and when a capture finds no access. `CaptureService.isAccessibilityEnabled` holds the result, and Settings shows it.

`GlobalHotkey` registers one Carbon hotkey and gives it its own id, so the handler of one hotkey ignores the other. The capture shortcut (`CaptureShortcut.spaceKey`) and `SendShortcut` (the key of `Command.sendClipboard`) use it. `SendShortcut` holds its hotkey only while a folder has skills. `SkillFolders.foldersChanged` tells it when that changes.

A serial queue reads the focused element of the app in front with a 0.4-second timeout. If the selected text attribute is empty, the service uses the selected range. Secure fields produce no note.

The service then looks for a web page. It reads `AXDocument` from the focused element and the window, and `AXURL` from the `AXWebArea`. The web area is the first ancestor of the focused element with that role, or else the first web area in the window. If a web page is in front, the service also reads the window title and the text of the whole web area. The text comes from the `AXTextMarkerRangeForUIElement` and `AXStringForTextMarkerRange` attributes, which WebKit and Chromium both have, with a 1.5-second timeout.

`CaptureService.save` turns the result into a `CaptureOutcome`:

| Selection | Web page | Outcome |
| --- | --- | --- |
| Any | Yes | `link`: `CaptureService.saveExternalLink` with the selected text, or else the page text |
| Text | No | `note`: `NotesStore.add`, with the new note |
| None | No | An error, which the service reports |

`saveExternalLink` is the one way that a link from outside becomes a note. The capture field, the bookmarklet and `piper://save` through `PiperSaveRequest`, Save Page of a browser paper, and a capture use it. It keeps the text in the `pages` table through `NotesStore.savePage`, at most `CaptureService.pageTextLimit` characters. For a link to a post on X with no text, `TweetCapture` reads the oEmbed of the post. `NotesStore.saveLink` finds a note by the link that `CaptureLinks.canonical` returns, so two links to one page share one note.

`AppDelegate.captured(_:)` shows the result. A link shows a `ReadingToast` card with Read Now. A note shows "Saved note", with a Send to <folder> button when a folder has a default skill for the text.

`Toast` owns one borderless, non-activating `NSPanel` at the bottom right corner of the screen. It owns the placement and the dismiss timer, and its `Toast.Metrics` hold its sizes and times. A new toast replaces the one on the screen. Piper never becomes the active application, so the browser keeps the keyboard.

The capture field reads its text through `CaptureDraft`: a note, a web link alone (`link`), the address of a site or a feed (`source`), or `# Name` alone on one line (`section`), which makes a folder of Notes. A `source` opens Add Feed, unless the reader presses Option-Return. A `/` command runs through `Send.run`.

### Notes And Undo

`NotesStore` reads every note from `PiperDatabase` on each change and keeps them in memory, with a `revision` that changes on each write. Each write goes to the database before the store changes, so a failed write leaves the notes as they were and throws.

The app has one undo stack: the `UndoManager` of `NotesStore`. `AppModel.undoManager` returns it, and `ArticleActions` and `TodayModel` register their steps on it. A change that records undo registers its inverse. An undo is itself a change, so it registers the redo on the same stack. A test store makes each change its own undo step, because a test runs no events.

`ArticleActions.setRead(_:ids:undoable:)` is the one way to change the state of an article. `markAllRead(feed:)` and `markAllUnreadRead()` call it for Mark All as Read on a feed and on Unread, and `FeedPaperModel.markAllRead(in:)` calls it for Today. The mark on open has no undo step. `FeedPaperController` and `ReaderPaperController` return the app stack from `windowWillReturnUndoManager`, so Edit > Undo and Edit > Redo on a paper go to it. `CaptureEditor` and `NoteTextEditor` give their text views their own `UndoManager`, so typing undo stays in the field.

## Agent Sessions

Three types in `Sessions/` of the application target hold the agent feature:

- `AgentSettings` holds the agents, their health, the default agent of a new session, and the `SessionRunner`. It makes each new session.
- `SkillFolders` holds the folders that have skills, the folder that is on or off, the default folder, and the default skill for links and for text. `Library` gives it the folder list. A `VaultWatcher` on each folder reads the skills again when a file below `.claude` changes.
- `Send` holds the Send actions: text, a note, the pasteboard, and a command of the capture field.

`Library.agentFolder` is the one rule that chooses the folder of a new session: the default folder of `SkillFolders`, or else the active folder. An extension of `AgentSession.State` gives the label, the color, and the symbol of each state, and each view that shows a state uses it.

`SessionRunner` in the `Agents` module owns every `AgentSession`. Each session is an `@Observable` object, so a view of one session redraws only when that session changes. A session records its agent, its model, its mode, and the session id of the agent in `resumeToken`. While Piper runs, the runner keeps one `LiveSession` for each session: the connection, the queued messages, the turn timer, the pending save, the stop reason, the cost, and the relaunch flag.

`SessionRunner.agents` holds each `AgentDefinition`. The `kind` of a definition, `claudeCode` or `acp`, gives its connection type. `SessionRunner.config(for:)` gives the agent, the model, and the mode that a session uses, with the defaults filled in. `ClaudeCodeConnection.agent(executable:model:mode:)` makes the Claude Code definition. `AgentSettings` keeps the executable, the model, and the `ClaudeCodeConnection.PermissionMode` in the preferences. An agent list that an older Piper stored has no kind, and reads as ACP agents. A stored session that does not decode stays in the database, and the runner reports it.

The runner reads only Agent Client Protocol (ACP) v1 terms. Each session has one `AgentConnection`, and the connection sends `AgentEvent` values to the runner:

| Event | Effect |
| --- | --- |
| `ready` | Stores the session id, the modes, and the config options of the agent |
| `update` | Applies one `session/update`: a part of a message, a tool call, a change to a tool call, the commands, the mode, the options, or the usage |
| `permission` | Adds a request. The session changes to `needsYou`, and the approval drawer shows the options of the agent. |
| `turnEnded` | Adds a result block with the time, the cost, and the failure, and ends the turn |

Each connection type tells the runner what the agent supports: `localCommands` take no context items, `readsDenialMessage` keeps a reply to a card in the same turn, `answersQuestions` allows `answer`, and `keepsAlwaysAsRule` tells whether an Always choice becomes a rule in the folder settings. `models` and `modes` fill the menus before the agent reports its own. A tool call and a request carry neutral fields: `kind`, `isQuestion`, the path, and the diffs. Only `ClaudeCodeConnection` knows the tool names of Claude Code. A session that an older Piper stored gets these fields from `restored` of its connection type when the runner loads it.

### Connections

`ClaudeCodeConnection` runs Claude Code with no adapter. It starts one `AgentProcess` with this command in the folder:

```
claude -p --input-format stream-json --output-format stream-json --verbose \
  --permission-prompt-tool stdio [--permission-mode <mode>] [--model <model>] [--resume <id>]
```

The mode is `auto` and the model is `sonnet` by default. An empty model omits `--model`. Claude Code takes a new model or mode only at start, so the runner closes an idle process after a change. A line of input that cannot be encoded ends the turn with the error and stops the process, because Claude Code would wait for it.

Each message is one JSON line on standard input. Each `ContextItem` goes after the text as a `Context file: <path>`, `Context link: <url>`, or `Context note:` line. A slash command takes the path, the address, or the note text as its argument. `SessionPane` takes the item on the screen from `SessionTarget.screenItem`, and `AgentSession.sharedContext` tells it whether the session already has the item.

`SessionEvent.parse` reads each line of standard output, and the connection turns it into ACP:

| Line | Event |
| --- | --- |
| `system` with subtype `init` | `ready` with `session_id`. The slash commands become a commands update. |
| `assistant` text | An agent message. A second text in one turn starts a new paragraph. |
| `assistant` tool use | A tool call with the kind of the tool. `Write`, `Edit`, `MultiEdit`, and `NotebookEdit` record the file. `Edit` records its diff. |
| `user` with a `tool_result` | A change of the tool call to completed or failed |
| `control_request` with subtype `can_use_tool` | A permission request with Allow Once, Always in the folder, and Deny. `AskUserQuestion` is a question. `Edit` and `Write` give their diffs. |
| `result` | `turnEnded` with the time, the cost, and the failure |

A message from a subagent carries a `parent_tool_use_id`, and the parser skips it. A request sends one `control_response` line with the `request_id`. A message that the reader sends while a request waits becomes the deny message of each waiting request, so Claude Code reads it in the same turn. Always also writes the rule from `PermissionRule` into `.claude/settings.local.json`. If that file exists and cannot be read, the write fails and the file stays as it is.

A turn fails when `is_error` is true, when the subtype is not `success`, or when `permission_denials` names a call that the reader did not deny.

`StdioAgentConnection` runs a command that speaks ACP, as JSON-RPC 2.0 with one message on each line. It sends `initialize` with no file system and no terminal capability, so the agent uses its own tools. Then it opens the session with `session/load` when the agent offers `loadSession`, with `session/resume` when it offers only `resume`, and with `session/new` in all other cases or when a load fails. The connection skips the history that the agent replays.

A prompt waits until the session opens, and goes out as `session/prompt`. The `stopReason` of the response ends the turn. Stop sends `session/cancel`. The connection changes the mode with `session/set_mode`, and the model with `session/set_config_option`, or with `session/set_model` for an agent that sends the older `models` list.

`AgentProcess` reads both pipes with a `readabilityHandler`, so an idle process holds no thread. Piper ignores SIGPIPE, so a write to a process that exited fails without a crash. The process starts through `zsh -l`, so it gets the PATH of the login shell.

`AgentProbe` checks the health of each agent for Settings. For Claude Code, it runs `claude --version` and `claude auth status`. For an ACP agent, it sends `initialize` and reads the answer. Each check stops after 10 seconds.

### Turns

At most two sessions are in a turn. Other turns wait. A timer stops a turn after 10 minutes of work. The timer stops while a request waits. After a turn, the process stays open for the next message. It ends on Stop for Claude Code, on a failure, on Delete Session, on a change of the model or the mode of Claude Code, or when Piper quits. Then the next message starts a new process that resumes the session.

`SessionRunner` stores each session at each change of state through a `SessionStorage`. `DatabaseSessionStorage` writes it to the `sessions` table of `PiperDatabase`. Quit asks before it stops sessions in a turn. `AppDelegate` also stops them on SIGTERM, because a child process keeps running after its parent exits.

## Vault

`Vault` lists every file and folder under the root and applies no rule about structure. `VaultFile` holds the path, size, modification date, text, title, and frontmatter problem. A scan reads at most `Vault.headerSize` bytes of each file. A larger text file has only its header in the scan, and `isHeaderOnly` is true. `Vault.file(_:)` reads the whole file. `VaultWatcher` wraps `FSEventStream` on a private queue and calls back on the main queue with the changed paths. A watcher with a `part` calls back only for a change to a path that contains it. `SkillFolders` uses `/.claude`. Piper has no polling timer for the folder.

`Vault(path:)` is the one place that turns a folder path into a root. It expands a tilde, standardizes the path, and resolves symbolic links. `Vault.defaultPath` is `~/Desktop/Wiki`, the folder that Piper uses when the reader has chosen none. Each read and write of a folder file goes through `Vault`. `Vault.append(_:to:)` is the one append. It puts one blank line between the old text and the new text.

`Library` stores the folder list and the active root in preferences. Only `changeWiki(to:)` changes the active root, and it scans the new root once. `Library.filesChanged(_:)` updates the entry of each changed file. A new or removed folder, or more than `Library.Metrics.incrementalLimit` paths, scans the folder again. A scan runs in the background. A failed scan keeps its message in `Library.scanError`, and the folder list shows it. See [Wiki files](../concepts/files.md).

## Reading And Editing

`FilePresentation` decides how the file paper shows a file. Markdown opens in the editor, other text in a read-only text view, and everything else in Quick Look. `FileEditor.showsFileSource` holds the choice of the Source tab.

### The Editor Page

The Markdown editor is the editor of Hubble.md, a Tiptap and React editor, in a `WKWebView`. `web/` holds its source:

- `web/vendor/hubble/` is a copy of `packages/editor` and `packages/ui` of Hubble.md. Its `README.md` names the source commit and the local changes.
- `web/src/` is the host: the bridge, the image and embed nodes, the highlight mark, the selection bar, the loss guard, and the theme of Piper.
- `make web` builds one file, `Sources/Piper/Resources/editor.html`, with the JS and CSS inline. The repository holds this file.
- `make test` runs `pnpm check` in `web/`: `tsc --noEmit`, ESLint, Vitest, and a build that must match `editor.html`.

`EditorPage` owns one web view for the file paper. A change of file sends a new `open` call to the same page, so the page loads once. Piper calls `open`, `replace`, `theme`, `scrollTo`, `find`, `flush`, and `assetChanged` on `window.piper`. The page sends `EditorMessage` values: `change` saves the text, `link` opens a link, `image` writes a pasted image to `<note>.assets/`, `lossy` marks a file read-only, and `capture` saves the selection as a note through `FileEditor.captureQuote`.

`AssetSchemeHandler` serves the files of the folder at `piper-asset://folder/<path>`, for images and embeds, through `Vault.containedURL`. `lossGuard.ts` parses a file, writes it back, and compares the text, the link targets, and the structure. If they differ, the rich editor is read-only, and `EditorBanner` offers the Source tab.

### The Page Bridge

`WebPageBridge` is the Swift side of the editor page and of the reader page. `call` sends `window.piper.<name>(...)` with each argument as JSON, and a call waits until the page posts `ready`. After a crash of the web content process, the bridge loads the page again, and the owner shows its last state again. Only the page loads in the main frame. `web/src/bridge.ts` holds the TypeScript types of the protocol of the editor page, and `WebPageBridgeTests` decodes the samples in `web/test/fixtures/`.

### Saving

`EditorSession` holds one Markdown file: its baseline, the editor text, its status, and its revision. `DiskChange.classify` compares the baseline, the editor text, and the disk text. `FileEditor.editors` keeps the session of the open file, and each session with text that is not on disk. A scan calls `EditorSession.diskChanged` for each file that changed. A conflict stops saves, and `EditorBanner` offers Reload or Keep Mine. `FileEditor.settleEditors` saves each session before a folder change and before quit.

### Command Palette

`CommandPaletteController` shows `CommandPaletteView` in a borderless child panel of the paper with the focus, or of the feed paper. A `PalettePrompt` turns the palette into one task: Go to File, New Note, New Folder, Add Feed, Rename Feed, or Move To. `PaletteResults` builds the rows of each task. Go to File searches the `search` table of `PiperDatabase`, the files of the active folder, and the folders of `FeedPaperModel.allFolderNodes()`. The main palette ranks files with `PaletteSearch.score` and finds lines with `PaletteSearch.excerpts`, off the main thread. Add Feed shows the import actions, or the feeds that `FeedDiscovery` finds for the address.

`WikiWorkspace` owns the navigation history of the file paper. `WikiLinks` resolves links.

## Link Reader

`NoteDetail` shows a note. A plain note shows `PlainNoteEditor`, which saves `ReaderMetrics.saveDelay` after the last edit. A saved link shows Reader, Web, or Editor, as `ViewerRegistry` picks. `FeedArticleDetail` shows an article in Reader or Web, as `ArticleTabs` picks.

`ArticleLoader` loads the page in a `WKWebView` outside the window and runs a script in an isolated content world. The script prefers an article container over the main page container. It returns headings, paragraphs, list items, quotes, code blocks, images, videos, video frames, and tables. If it finds no structured blocks, it splits the container text at blank lines. The loader keeps the newest 64 articles of the launch. It uses the kept page text, from `NotesStore.pageText(for:)` or from the article, when the load fails, or when the kept text has more than 2.5 times the words of the loaded article.

A second `WKWebView` loads `Resources/reader.html`, which allows no network requests. `ReaderPageView` calls `window.piper.render` with the article, through `WebPageBridge`. The page draws the text with `textContent`, so page markup never runs. Capture in its selection bar comes back as a `ReaderAction`, and the detail view saves it as a note.

`BrowserRegistry` in `PaperDesk` owns each `BrowserPage`, a macOS 26 `WebPage`, by `BrowserPageID`: a browser paper, or the Web tab of an article or a saved link. A page stays while its paper shows the Web view, and the registry releases it when the paper closes or leaves the Web view. `BrowserView` draws the page, its progress, and its failure. `BrowserAddress` turns typed text into an address or a search.

`Info.plist` sets `NSAllowsArbitraryLoadsInWebContent`, so WebKit can load HTTP pages. Other network requests keep the default App Transport Security policy.

## Feeds

`FeedStore` owns the feeds and their articles in `PiperDatabase`. See [Local storage](../concepts/storage.md#feeds-and-articles).

The parser in `Sources/Modules/Feeds/RSParser` is a copy of the RSParser of NetNewsWire. It reads RSS, Atom, RSS-in-JSON, JSON Feed, and OPML. Its `README.md` names the upstream commit and lists the local changes.

A refresh has these steps:

1. A timer in `FeedStore` runs every 60 seconds. It takes each feed whose `nextFetch` is in the past.
2. `FeedFetch.get` sends a conditional GET with the stored ETag and Last-Modified values. `FeedStore` queues due feeds in one store-wide queue, subscriptions ahead of suggested feeds, and shares a 4-slot `FeedFetchLimiter` with `SiteScan` so at most 4 feed fetches and site probes run at the same time across the app. `FeedStore.fetching` holds only the active slots.
3. A 304 answer changes nothing. A new body goes to the parser, and `FeedFetch.articles` makes one `Article` for each item.
4. `PiperDatabase.insertOrUpdateArticles` keeps the status of an article that exists, so a refresh keeps the read marks. An article that matches its stored row keeps the row and its search entry as they are.
5. A success sets `nextFetch` to 30 minutes later. Each failure in a row sets a longer wait, from `FeedFetch.waitHours`.

The fetches of one refresh reload `FeedStore` at most once in `FeedStore.reloadDelay`, and the end of the refresh reloads it once more. `FeedStore.round` is the `FetchRound` that `FetchStrip` shows. After a refresh, `FeedStore` prunes the database at most once an hour, keeping the articles and sessions of open reader papers.

A list of articles reads `FeedStore.listArticles`, which leaves out the bodies. `FeedStore.article(_:)` reads one whole article. The Today tab counts its articles with `FeedStore.todayUnreadCount`, so the count builds no rows.

`FeedDiscovery.find` takes the address of a site or a feed. If the address is a feed, it returns that feed. If not, `HTMLFeedFinder` reads the feed links of the page. `OPMLImport` reads an OPML file, with the feeds in folders, and writes the subscriptions. `OPMLImport.netNewsWireFile` is the OPML file of the On My Mac account of NetNewsWire.

`FaviconStore` finds the icon of each host. It reads the icon links of the home page with `HTMLMetadataParser`, then tries `/favicon.ico` and the Apple touch icons, up to 4 uncached hosts at once. It keeps the first answer that ImageIO reads as an image, as a file in `Favicons/`. Each `SiteIcon` loads its image in a task keyed by its host.

`ArticleActions`, at `AppModel.articleActions`, holds the article verbs: the read mark, the favorite, open in the browser, copy the link, open as a paper, and save to a folder or a file. Both open verbs mark the article as read, with no undo step. `TodayModel.unsubscribe(feed:)` saves each favorite article of the feed as a saved link before it removes the feed. `FeedStore.unsubscribe` also ignores the site, so a scan does not suggest it. The undo restores the `FeedSnapshot` of the feed: its articles, its read pages, and its suggestions.

## History Scan

`SiteScan` in the application target reads the browser history and feeds two views: the suggested posts of Today, and Recently Read. `AppDelegate` calls `SiteScan.start()` at launch, which scans at once and then each `scanInterval`, one hour. `AppModel` makes the scan but does not start it, so a test reads no history of the user. While `SiteScan.usesHistory` is false, no scan runs. A scan has these steps:

1. `DefaultBrowser.current()` asks macOS for the default browser, and `BrowserCatalog.profiles(ofBrowser:)` finds each of its profiles that has a history database. Safari keeps its main history in `Safari/History.db` and the history of each profile under `BrowserCatalog.safariProfiles`. `SiteScan` reads no other browser.
2. `HistoryReader` reads the visits and the titles of the last 7 days (`HistoryDigest.days`) of all profiles, from a private copy of each database through `DatabaseCopy`, so another app cannot lock the file and the original does not change. `BlockedSites` drops the blocked sites and the private hosts. A blocked or broken profile does not stop the others. If Piper can read no profile, the state becomes `failed`, and the stored suggestions and pages stay.
3. `HistoryDigest` ranks the sites with `Decay` and keeps 30 sites at most. It leaves out the sites that the user subscribes to or ignores. It also counts the visits of each site.
4. `FeedDiscovery.find` loads the home page of each ranked site through the 4-slot `FeedFetchLimiter` of `FeedStore`, if the last look is older than `checkInterval`, 7 days. A look with no network does not count.
5. `FeedStore.replaceSuggestions` saves one `Suggestion` for each site. It adds a feed with the mode `suggested` for each new site with a feed, and removes the feed of each site with no visit. The ignored rows stay, and so does a feed with a favorite article.
6. `FeedStore.refreshSuggested` fetches each suggested feed whose `nextFetch` is in the past, with the same conditional GET and the same waits as a subscription. `FetchStrip` does not show these fetches.
7. `ReadLog` groups the visits by page and matches them to articles with `PageMatcher`. `FeedStore.replaceReadPages` saves the pages and marks the matched articles as read.

`PageMatcher` compares the host and the path, without `www.`, the query, and the last slash. If the posts of a site differ only by their query, the query counts too, without tracking parameters. `ReadLog` keeps a page only if it has a path and a title, and if it matches an article or its site has a feed. For a subscription whose home page has a path, only the pages under that path belong to the feed.

A page marks its article as read when it first matches, and again after a later visit. So an article that the user marks as unread stays unread until the next visit. A favorite does not change.

`FeedStore.feeds` holds only the subscriptions, and `FeedStore.suggestedFeeds` holds the suggested feeds, so no list, count, search, or OPML export takes a suggested feed by accident. `FeedStore.activeSuggestions` gives the sites that Piper suggests now. The scan sends no data to an agent.

After each scan, `SiteScan` writes `HistoryRead.logLine` to the unified log, in the category `SiteScan`. The line has only counts: the profiles found, read, blocked, and with an error, and the visits before and after the block list. Do not add a URL, a host, a title, a profile name, or a path to it. To read the line, run this command:

```sh
/usr/bin/log show --last 1h --predicate 'subsystem == "com.piper" AND category == "SiteScan"'
```

## QA Mode

A debug build that starts with `-PiperQA YES` is in QA mode. A test uses QA mode to drive Piper while the user works in another app.

- `QA.activate` replaces `NSApp.activate`, so Piper never becomes the active app. The capture service does not start.
- `QAScripts` runs JavaScript in the editor page. A test posts the distributed notification `com.piper.qa.eval` with the body of an async function. Piper writes the result to the file that `-PiperQAResult` names.
- The distributed notification `com.piper.qa.do` runs one command on the papers: `capture`, `key`, `focus`, `open`, `reader`, `appearance`, or `shot`. See `QAScripts` for the syntax.
- In QA mode, `PaperKey.focusedWindow` is the paper that QA gave the focus, because Piper has no key window while it is not active.

A release build has no QA mode.

## Source Map

| Source | Responsibility |
| --- | --- |
| [App/PiperApp.swift](../../Sources/Piper/App/PiperApp.swift) | `AppDelegate`, menus, the menu bar item, the capture results, `piper://save`, and quit |
| [App/CommandRunner.swift](../../Sources/Piper/App/CommandRunner.swift) | `CommandRunner`, which runs each `Command` and owns Settings, the command palette, its prompts, and the note editor windows |
| [App/Command.swift](../../Sources/Piper/App/Command.swift) | `Command`, the table of app actions with their titles, keys, and menus, and `CommandKey` |
| [App/AppModel.swift](../../Sources/Piper/App/AppModel.swift) | The container of the database, the stores, `Library`, and `FileEditor`, with the state that the papers share |
| [App/AppDefaults.swift](../../Sources/Piper/App/AppDefaults.swift) | The preference keys |
| [App/PiperTheme.swift](../../Sources/Piper/App/PiperTheme.swift) | The shared colors, fonts, and type sizes. Each feature keeps its own sizes, times, and colors in a `Metrics` enum next to its views. |
| [App/Messages.swift](../../Sources/Piper/App/Messages.swift) | `Messages`, the one channel for messages and errors |
| [App/Toast.swift](../../Sources/Piper/App/Toast.swift) | `Toast`, the one panel that shows messages and the card of a saved page |
| [App/GlobalHotkey.swift](../../Sources/Piper/App/GlobalHotkey.swift) | One Carbon system hotkey with its own id |
| [App/SettingsWindow.swift](../../Sources/Piper/App/SettingsWindow.swift) | The Settings window and its panes |
| [Capture/](../../Sources/Piper/Capture) | `CaptureService`, `CaptureShortcut`, `CaptureDraft`, `RowTime`, the capture field, the note editor sheet, `ReadingToast`, `TweetCapture`, and `PiperSaveRequest` with the bookmarklet |
| [Nodes/](../../Sources/Piper/Nodes) | `Node`, `NodeID`, `NodeSite`, `NodeSource`, `DatabaseSource`, `DiskSource`, `NodeRouter`, and `FolderHistory` |
| [Papers/PaperDesk.swift](../../Sources/Piper/Papers/PaperDesk.swift) | The one way to open a paper, the feed paper, the reader papers, the session panel, their placement, and the focus |
| [Papers/FeedPaperModel.swift](../../Sources/Piper/Papers/FeedPaperModel.swift) | `PaperItem`, `DeskMarks`, and `FeedPaperModel`, the navigation and the verbs of the feed paper |
| [Papers/FolderPaperView.swift](../../Sources/Piper/Papers/FolderPaperView.swift) | The header, the capture field, the list, the row actions, the context menus, and the list keys |
| [Papers/PaperDeskState.swift](../../Sources/Piper/Papers/PaperDeskState.swift) | `PaperTab`, `TabColor`, and the restored state of the feed paper |
| [Papers/OpenPapers.swift](../../Sources/Piper/Papers/OpenPapers.swift) | `OpenPapers`, the saved list of open reader papers and their focus |
| [Papers/PaperFrames.swift](../../Sources/Piper/Papers/PaperFrames.swift) | The saved frames of the papers, the rules that keep a paper on the screen, and the double-click setting |
| [Papers/](../../Sources/Piper/Papers) | The windows, the tabs, the rows, `RecentNotice`, the reader paper and its header, the keys, and the hint strip |
| [Today/](../../Sources/Piper/Today) | `TodayModel`, the verbs of notes and articles, `FileTarget`, and `FetchStrip` |
| [Feeds/](../../Sources/Piper/Feeds) | `ArticleActions`, `FeedArticleDetail`, `SiteIcon`, `SiteScan` with `DefaultBrowser`, `ReadLog`, `DayGroup`, and the Feeds settings |
| [Readers/](../../Sources/Piper/Readers) | The Reader tab, the browser page, `ViewerRegistry`, `ArticleTabs`, note details, file previews, the editor page, and the tabs at the bottom of a paper |
| [Readers/WebPageBridge.swift](../../Sources/Piper/Readers/WebPageBridge.swift) | The calls, the ready queue, the crash reload, and the navigation rule of the editor page and the reader page |
| [Library/](../../Sources/Piper/Library) | `Library`, `FileEditor`, and `EditorSession` with the conflict rules |
| [Sessions/](../../Sources/Piper/Sessions) | `AgentSettings`, `SkillFolders`, `Send`, `SendShortcut`, `DatabaseSessionStorage`, the state labels, the session pane, the transcript views, the composer, the session card, and the detached session panel |
| [CommandPalette.swift](../../Sources/Piper/CommandPalette.swift) | The command palette and its prompts |
| [PaletteSearch.swift](../../Sources/Piper/PaletteSearch.swift) | The fuzzy score of the palette and the line search |
| [ReadingAppearance.swift](../../Sources/Piper/ReadingAppearance.swift) | Reading themes, fonts, and appearance, and `ReadingSettings`, the four reading preferences with their defaults |
| [SharedViews.swift](../../Sources/Piper/SharedViews.swift) | `IconButton`, `Rule`, `EmptyPane`, and `PickRow`, which views in several folders use |
| [WikiWorkspace.swift](../../Sources/Piper/WikiWorkspace.swift) | Navigation history and link resolution |
| [QAHooks.swift](../../Sources/Piper/QAHooks.swift) | QA mode: no activation, and scripts in the editor page |
| [Modules/PiperDatabase/](../../Sources/Modules/PiperDatabase) | The schema, the queries, the prune, and the migration |
| [Modules/Notes/](../../Sources/Modules/Notes) | The notes store, link rules, and capture text helpers |
| [Modules/Feeds/](../../Sources/Modules/Feeds) | The parser, the feed store, refresh, feed discovery, favicons, the posts per week of each feed, the match of pages to articles, and OPML |
| [Modules/History/](../../Sources/Modules/History) | History sources, history reads, the digest, the decay rank, and blocked sites |
| [Modules/Agents/](../../Sources/Modules/Agents) | Skill discovery, command parsing, sessions, the JSON stream, allow rules, and the session runner |
| [web/](../../web) | The source of the editor page |
