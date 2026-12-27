---
title: "Capability Status"
summary: "What Piper implements, the tests or checks behind each feature, and the known gaps"
read_when:
  - Checking whether a feature exists
  - Choosing release validation work
---

# Capability Status

This table describes the source on December 26, 2026. Implemented means that the code exists and has the evidence shown. It does not mean that the feature is ready for distribution. Test names refer to classes and suites under `Tests/`.

## Capture

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Notes, note folders, and the capture field of Today and Notes | Implemented | `NotesStoreTests` (add, update, move, delete with undo), `DatabaseSourceTests` (folders from the folder names), `TodayModelTests` (empty note folders) |
| A web link in the capture field saves a link note, and the address of a site or a feed opens Add Feed | Implemented | `CaptureServiceTests` (saveExternalLink), `CommandPalettePromptTests` (Add Feed). The capture field keys have no automated UI test. |
| Capture field draft that survives a restart | Implemented | Stored in UserDefaults. No automated test. |
| Note editing on a note paper, in a sheet, and in a window | Implemented | `NoteTextEditorTests`, `ReleaseTests` (save after delete), `QuitSafetyTests` |
| Command-N, New Capture, and the menu bar item open the capture field | Implemented | `PaperDeskTests`. The keys and the menu bar item are not checked in the app. |
| Selection capture with double Shift or Control-Option-Space | Implemented, compatibility unverified | `PiperTests` (gesture), `ReleaseTests` (selection range), `CaptureServiceTests` (a note outside a browser, Piper in front, access revoked). The app matrix in [Validate a build](validate.md#selection-capture-checks) is open. |
| A capture on a web page saves a link note with the selected text or the page text | Implemented, compatibility unverified | `CaptureServiceTests` (link note, dedupe, selected text first, length cap). Not checked in Safari or Chrome with Accessibility access. |
| Source URL from the source app | Partial | Only when the app exposes an HTTP or HTTPS `AXDocument` value, or an `AXURL` value on its web area |
| Page text for a page behind a login | Implemented, compatibility unverified | `NotesStoreTests` (pages by canonical address), `ArticleReaderTests` (page text to article). The text marker attributes are not checked in a browser. |
| Posts on X saved with their text | Implemented | `TweetCaptureTests`, `CaptureServiceTests` (oEmbed and fallback) |
| Save from any browser with the bookmarklet and `piper://save` | Implemented | `PiperSaveRequestTests` |
| Arbitrary capture shortcut | Not implemented | Two presets only |
| Share menu extension | Not implemented | See [Release readiness](readiness.md) |
| Local SQLite persistence | Implemented | `PiperDatabaseTests` (schema, WAL, upserts, prune, search), `PiperMigrationTests` (older databases), `AppModelTests` (one shared database), `ReleaseTests` (no seeded content) |
| Image and file attachments | Not implemented | Text only |

## Agent Sessions

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Skill discovery from `.claude/skills` | Implemented | `FolderSkillTests`, `AgentSettingsTests` (switch, refresh, skill file change) |
| Sessions over stream-json input and output, with turns, resume after a stop or a restart, stop, turn timeout, and a limit of two turns | Implemented | `SessionRunnerTests` with a script in place of `claude`. A spike against Claude Code 2.1.276 confirmed the protocol. |
| The approval drawer with the options of the agent, and question cards for `AskUserQuestion` | Implemented | `SessionRunnerTests`, `ACPAgentTests`, `SessionHelperTests`. The drawer has no automated UI test. |
| ACP agents over stdio: `initialize`, `session/new`, `session/load` with no replay, `session/resume`, prompts, permission requests, cancel, modes, and models | Implemented | `ACPAgentTests` and `ACPMessageTests` with a script in place of the agent. A spike against OpenCode 1.2.27 confirmed `initialize` and `session/new`. Not checked with a full turn of a real ACP agent. |
| Settings > AI: agent health, Add ACP Agent, and the defaults of new sessions | Implemented | `AgentProbeTests`, `AgentSettingsTests` (agents persist, unreadable list, missing agent). The tab has no automated UI test. |
| Tool calls of a finished turn in one line, by tool kind | Implemented | `TranscriptFoldTests` |
| The JSON stream parser, allow rules, the diff, and `@` mentions | Implemented | `SessionEventTests`, `SessionHelperTests`, `SessionCardTests` (the `@` list) |
| Sessions stored across restarts | Implemented | `SessionRunnerTests`, `PiperDatabaseTests`, `AppModelTests` (one database for notes, feeds, and sessions) |
| The session card, its pill and detached panel, and the Agents tab | Implemented | `SessionCardTests`, `PaperLayoutTests` (room for the pill), `DatabaseSourceTests` (Agents). The views have no automated UI test. |
| Send to Agent from a row, and Send Clipboard with Control-Option-W | Implemented | `AgentSettingsTests` (editable draft, a skill for each note, the pasteboard saved once) |
| Slash commands in the composer and the capture field | Implemented | `SlashCommandTests`, `AgentSettingsTests` (composer command saves a note). The skill list has no automated UI test. |
| The Send button of the capture toast | Implemented | Manual checks only |
| A per-session agent, model, and mode | Implemented | `ACPAgentTests`, `AgentSettingsTests` (Sonnet in Auto by default). The composer menus have no automated UI test. |
| Interrupt a turn and keep the process | Partial | An ACP agent keeps its process after Stop (`ACPAgentTests`). Claude Code ends its process, and the next message resumes the session. |
| A notice when a turn ends or needs you | Not implemented | The count on the Agents tab and the state of each session change. Piper shows no toast. |

## Papers

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Feed paper with the fixed tabs, a tab for each folder, and the restored state | Implemented | `PaperDeskStateTests` (state, column, colors, removed folders), `FolderHistoryTests`. Keys not checked in the app. |
| Folders as lists: breadcrumbs, Back, Forward, and Up, with the selected row kept in each folder | Implemented | `FolderHistoryTests`, `ArticleActionsTests` (selection on navigation), `PaperLayoutTests` (header tiers) |
| Reader papers: placement, cascade, focus of an open item, Escape, and Next Paper | Implemented | `PaperDeskStateTests` (placement, free places, sizes of each kind). Escape and Command-` not checked in the app. |
| Open reader papers restored across restarts with order, frames, views, browser addresses, focus, and prune protection | Implemented | `PaperDeskStateTests` (`OpenPapers` round-trip and corrupt entries), `PaperDeskTests` (all six paper kinds, cascade slots, screen clamp, focus across deactivation, deleted items), `PiperDatabaseTests` (kept articles and sessions) |
| Move, resize, and zoom a paper, and keep its frame | Implemented | `PaperDeskStateTests` (saved frames, the frame limit, the clamp to the screens, the minimum sizes, the resize band, zoom, the double-click setting). A real drag of an edge, the pointers, and a change of displays are not checked in the app. |
| Paper keys and the hint strip | Implemented | `PaperKeysTests`, `ReaderPageTests` (a letter goes to the paper) |
| Automatic refresh on file changes | Implemented | `VaultWatcherTests`, `WikiRefreshTests` |
| Create a folder from the UI | Implemented | New Folder makes a folder on disk or a note folder. No automated test of the disk folder. |
| Add and remove folders | Implemented | `WikiFoldersTests` |
| Command palette and Go to File | Implemented | `PaletteSearchTests`, `CommandPaletteTests`, `CommandPalettePromptTests` (full-text and disk results, subfolders) |
| Back and forward history of the file paper | Implemented | `WikiWorkspaceTests` |
| Wiki links and heading anchors | Implemented | `WikiWorkspaceTests`, `WikiEditingTests`, `web/test/paths.test.ts`, `web/test/anchors.test.ts` |
| Markdown editing with automatic save | Implemented | `WikiEditingTests`, `EditorPageTests`, `QuitSafetyTests` |
| Frontmatter kept through a save | Implemented | `EditorPageTests`, `FrontmatterTests` |
| Conflict with a change on disk | Implemented | `WikiEditingTests`, `WikiRefreshTests`, `QuitSafetyTests` |
| Read-only Preview for syntax that a save would drop | Implemented | `web/test/lossGuard.test.ts`, `EditorPageTests` |
| Source editing for Markdown, read-only source for HTML | Implemented | `EditorPageTests`, `FilePreviewTests`, `SourceViewTests` (line wrap) |
| Pasted images and HTML embeds | Implemented | `WikiEditingTests` (image files, asset scheme). Embeds not checked in the app. |
| Highlight and Capture in the selection bar of a file | Implemented | `EditorPageTests` (highlight), `TodayModelTests` (capture saves the quote), `web/test/highlight.test.ts`, `web/test/readerLayer.test.ts` |
| Previews for non-Markdown files | Implemented | `FilePreviewTests` |
| Markdown rendering | Partial | The Hubble.md editor with GFM. Link titles and table alignment open read-only. |
| Find in the open file and on a web page | Implemented | The find bar of the editor and of the browser page. Not checked in the app. |
| Concurrent external edits | Partial | A three-way compare before each save. No shared lock. |

## Feeds

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Feed parsing: RSS, Atom, RSS-in-JSON, JSON Feed, and OPML | Implemented | `RSSParserTests`, `AtomParserTests`, `RSSInJSONParserTests`, `JSONFeedParserTests`, `OPMLTests`, with the fixtures of NetNewsWire |
| Subscriptions, refresh, read marks, favorites, and the Today switch of each feed | Implemented | `FeedStoreTests` (conditional GET, failure waits, prune, unread counts, stable ids), `FeedFetchTests`, `TodayModelTests` (Hide in Today with undo) |
| Add Feed by a site domain or a feed address | Implemented | `FeedDiscoveryTests`, `HTMLLinkTests`, `CommandPalettePromptTests` |
| Rename and unsubscribe with undo, and favorites kept as notes | Implemented | `SourcesTests` (rename, Today switch, unsubscribe) |
| Import and export of OPML, and import of NetNewsWire subscriptions | Implemented | `OPMLImportTests`, `SourcesTests` (round trip). Not checked on a real NetNewsWire file. |
| History of all profiles of the default browser, read each hour, with a switch and blocked sites | Implemented | `HistoryTests` (profiles, titles, digest, decay, blocked sites), `SourcesTests` (default browser only, access, the switch), `SiteScanTests` (several profiles, weekly look for feeds, offline, failed scans). A scan of a fictional Safari history ran in PiperQA on December 23, 2026. A scan of a real Safari history with several profiles ran in the signed app on December 23, 2026. |
| Suggested sites, with Subscribe and Ignore | Implemented | `FeedStoreTests` and `PiperDatabaseTests` (suggested feeds, ignored sites), `SourcesTests` (no list, count, or export; undo), `SiteScanTests` (a site with no visit, favorites). The menus, Command-Z, and VoiceOver are not checked in the app. |
| Recently Read, and articles marked as read after a visit in the browser | Implemented | `PageMatcherTests`, `SiteScanTests` (matches, read marks, notices), `DatabaseSourceTests` (day groups), `SourcesTests` (browser papers). The notices for a switch that is off, an unsupported browser, and a scan in progress are not checked in the app. |
| Posts per week of each feed | Implemented | `FeedStoreTests` (feed stats), `SourcesTests` (rate) |
| Favicons | Implemented | `FaviconTests`, `HTMLMetadataTests` |
| Unread in day groups, and Mark All as Read with undo | Implemented | `ArticleActionsTests` (Mark All as Read, off feeds, undo on the paper or in the toast), `FeedStoreTests` (no limit on Unread) |

## Today And The Reader

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Today: Current Reading, Incomplete, and Unread of the last 7 days with at most three suggested posts | Implemented | `DatabaseSourceTests` (recent unread and open papers, groups, kept unread, suggested posts, count) |
| Row verbs: favorite, read mark, Move To, Send to Agent, copy, and delete, as buttons, keys, and menu items | Implemented | `TodayModelTests` (each verb, undo, Move To a note folder, a folder, and a file), `ArticleActionsTests` (article keys, Move To and Delete keys). The keys need the user. |
| VoiceOver reads a row as one item with its buttons | Implemented | Not checked with VoiceOver |
| Reader, Web, and Editor tabs of a saved link, and Reader and Web of an article | Implemented | `ViewerRegistryTests`, `ArticleTabTests` (the tab of each site and each article) |
| Reader extraction and page text | Implemented | `ArticleReaderTests` (structure, images, tables, code, cache, cancel) |
| Capture in the Reader tab | Implemented | `TodayModelTests` (capture saves the quote) |
| Browser papers and the Web tab | Implemented | `BrowserPageTests` (zoom, lazy load, registry), `BrowserAddressTests` |
| Reading position | Not implemented | An article opens at its top. |
| Text style popover and Summary in the Reader tab | Not implemented | The Reader tab has one style. The reading preferences apply to the file paper only. The Reader tab has no summary. |

## Distribution

| Capability | Status | Evidence or limit |
| --- | --- | --- |
| Developer ID signing and notarization | Verified for 0.1.1 | Apple accepted the 0.1.1 arm64 DMG on September 22, 2026. Stapling and Gatekeeper checks passed. |
| Installation on a clean Mac | Open | See [Release readiness](readiness.md) |
