---
title: "Validate A Build"
summary: "Automated tests and manual acceptance checks for capture, the papers, and distribution"
read_when:
  - Testing a build before regular use
  - Recording application compatibility
  - Preparing a release
---

# Validate A Build

Run the automated tests first. Then do the manual checks for the area that changed. Use a disposable Wiki folder for every manual check. Piper has no sample mode.

## Automated Tests

1. Open a terminal in the repository root.
2. Run `make test`.

The tests use temporary folders and temporary databases. `make test` also runs `pnpm check` in `web/`. Each module has a test target:

| Target | Covers |
| --- | --- |
| `PiperCoreTests` | Frontmatter parsing, sites, and browser addresses |
| `PiperDatabaseTests` | The schema, upserts, prune, suggested feeds, read pages, full-text search, and the migration of the older databases |
| `NotesTests` | The notes store, undo, saved links, and page text |
| `HistoryTests` | Browser sources, history reads, the digest, the decay rank, and blocked sites |
| `FeedsTests` | The feed parser, the feed store, refresh, feed discovery, favicons, OPML import, suggested feeds, and the match of pages to articles |
| `AgentsTests` | Sessions, the JSON stream, ACP agents, skills, and slash commands |
| `VaultTests` | Scans, path safety, reads, writes, and the watcher |
| `PiperTests` | The app: Today, the history scan, Recently Read, the folders, the verbs, the papers, the keys, capture, the palette, editing, previews, and quit safety |

The tests do not cover most of the UI or the global shortcut path.

## Capture Checks

1. Run `make run`.
2. Make another app active. Select New Capture in the menu bar icon. Make sure that the feed paper shows Today with the cursor in the capture field.
3. Select the Feeds tab, then press Command-N. Make sure that the feed paper changes to Today with the cursor in the capture field.
4. Type a note and press Return. Make sure that the note saves in Notes. Today does not show it until you open it.
5. In a browser, open an article of Julia Evans and copy its address. Paste it in the capture field and press Return. Make sure that the toast says Saved, and that the link shows in Notes.
6. Paste `jvns.ca` and press Return. Make sure that Add Feed opens and finds the feed. Paste it again and press Option-Return. Make sure that Piper saves it as a link.
7. Select the Notes tab. Type `# Research` and press Return. Make sure that the Research folder shows.
8. Type text in the capture field, and do not press Return. Restart Piper.
9. Make sure that the notes, the folders, the tab, and the capture field draft are still there.

## Today And Feeds Checks

1. Add the feeds `https://jvns.ca/atom.xml` and `https://inessential.com/feed.json`.
2. Make sure that Today shows the unread articles of the last 7 days under Unread, with the count on the tab.
3. Open an article and a note. Make sure that the article moves to Current Reading and the note shows under Incomplete. Close both papers. Make sure that they leave Today.
4. Select a row with the keyboard. Make sure that the buttons of the row show without the pointer.
5. Press K, E, and B on an article. Make sure that each key acts as the capture guide says, and that Command-Z undoes K and E.
6. Press F. Move a note into a folder of Notes, and into a Markdown file. Make sure of the result on disk.
7. Turn on VoiceOver. Make sure that VoiceOver reads each row as one item, and reaches each button as a separate button.
8. Control-click a feed in Feeds and select Hide <feed> in Today. Make sure that Today shows no articles of the feed, and that the setting survives a restart.
9. Select Import OPML File in the command palette. Import an OPML file. Make sure that its feeds show in Subscriptions.
10. Select Feeds > Unread. Make sure that it shows every unread article of the feeds, in day groups, and that the tab and the header give the same count.
11. Press Shift-Command-K on Unread. Make sure that every article is read, and that Command-Z brings them back.
12. Control-click a feed and select Unsubscribe. Make sure that its favorite articles stay in Notes as links, and that Undo restores the feed.

## Browser History Checks

These checks need a real browser history and real input. Before you start, copy `~/Library/Application Support/Piper`. In your default browser, read some posts of a site that has one feed, of a site that has several feeds, and of a site that you subscribe to.

1. Set Safari as the default browser, and turn off Full Disk Access for Piper. Select Feeds > Recently Read. Make sure that it says that Piper cannot read Safari history. Select Open Privacy Settings. Make sure that System Settings opens at Full Disk Access.
2. Give Piper Full Disk Access and open it again. Make sure that Recently Read shows "Reading Safari history" during the first scan, then the pages of the last 7 days in day groups. Make sure that Settings > Feeds does not show Open Privacy Settings.
3. Select Today. Make sure that Unread shows at most three suggested posts, that each one has "Not subscribed" and a Subscribe button, and that the count on the tab does not include them.
4. Read a post of a subscribed site in the browser. Select Scan Again in the More menu of Recently Read. Make sure that the page shows at the top, and that the post is read in its feed.
5. Control-click a suggested post in Today. Make sure that the menu starts with Subscribe and Ignore. Do the same for a row of a suggested site in Recently Read.
6. Select Subscribe on a post of a site with one feed. Make sure that the feed shows in Subscriptions. Press Command-Z. Make sure that the suggested post returns.
7. Select Ignore on a suggested post. Make sure that its site leaves Today and Recently Read. Press Command-Z. Make sure that it returns.
8. Select Subscribe on a post of a site with several feeds. Make sure that Add Feed opens and lists the feeds. Select one, and make sure that it shows in Subscriptions.
9. Press Shift-Command-N. Make sure that the empty Add Feed prompt lists only the two imports.
10. Press Command-P and type `Recently Read`. Make sure that Return shows the list.
11. Turn on VoiceOver. Make sure that the actions of a suggested post and of a row in Recently Read include Subscribe and Ignore.
12. Turn off Use Browser History in Settings > Feeds. Make sure that Today shows no suggested post, and that Recently Read says that browser history is off. Select Use Browser History there. Make sure that a scan starts.
13. Set a browser that Piper does not support as the default browser, then select Scan Again. Make sure that Recently Read names the browser. Select Add Feed, and make sure that the prompt opens.
14. In a browser with two profiles, such as Safari or Chrome, read one post of a site in each profile. Set the browser as the default browser, then select Scan Again. Make sure that Recently Read shows both posts. Run the `log show` command of [History scan](../internals/architecture.md#history-scan). Make sure that the last line counts each profile as found and read.

## Claude Checks

Use a copy of a folder with skills, because a session changes files.

1. Add the copy with Add Folder. Make sure that Settings > AI shows the folder, the path of `claude`, and a green dot for Claude Code.
2. Save the address of an article of Julia Evans as a link. Select Send to Agent on its row. Send the draft. Make sure that the Agents tab shows the session as Running, then Done or Failed.
3. With Auto, send a link to a skill that fetches the page. Make sure that the session shows Done.
4. Select Ask Every Time in Settings > AI > Claude Code > Permissions. Send a link to a skill that needs a shell command. Make sure that the session shows Needs you.
5. Open the session. Select Deny in the drawer. Make sure that Claude continues and names the denied call.
6. Send the link again. Select Always in <folder> in the drawer. Make sure that `.claude/settings.local.json` in the folder has the rule.
7. Select Open on a tool row that wrote a Markdown file. Make sure that the file paper opens the file.
8. Press Option-Command-C on a reader paper. Make sure that the session card opens with a chip for the item. Select Pop Out, then Dock in the Paper. Make sure that the card returns to the reader paper.
9. Type a question and press Return. Make sure that the transcript shows the tool calls and the answer. Send a second message in the same session.
10. Type `@` and a part of a file name. Make sure that the file list shows, and that Tab adds the file.
11. Select the Agents tab. Make sure that the list shows every session with its state and folder. Open a session. Make sure that it opens on a reader paper.
12. Type `/` in the capture field of Today. Make sure that the skill list shows. Press Tab, type a URL, and press Return.
13. Copy a URL in another app and press Control-Option-W. Make sure that the URL saves in Notes and that a draft session opens with the default skill.
14. Capture a selection with double Shift in an app that shows no web page. Make sure that the toast shows a Send to <folder> button, and that the button opens a draft.
15. Start a turn and quit Piper. Make sure that Piper asks before it stops the turn. Open Piper again. Make sure that the session shows "Piper quit before the turn finished." and continues after a new message.

To test resume, start a turn and select Stop. Send another message. Make sure that `ps` shows `--resume` in the new `claude` process, and that Claude knows the earlier messages.

## ACP Agent Checks

Use a copy of a folder, because a session changes files. Install an ACP agent, such as OpenCode, and sign in to it in Terminal.

1. In Settings > AI, select Add ACP Agent, then OpenCode. Select Add. Make sure that the OpenCode row shows a green dot and a version.
2. Open the session card. In the composer footer, select OpenCode in the agent menu.
3. Send a message that needs a file edit. Make sure that the model and mode menus show the lists of OpenCode after the agent starts.
4. If the agent asks for approval, make sure that the drawer over the composer shows the buttons of OpenCode. Select the allow button.
5. Make sure that the finished turn shows one line for its tool calls. Select the line, and make sure that the tool calls show.
6. Select Stop during a turn. Make sure that the transcript shows "Stopped." and that the next message continues in the same process.
7. Quit Piper and open it again. Send a message in the same session. Make sure that the agent knows the earlier messages and that the transcript does not show them twice.

## Selection Capture Checks

Before you start, allow Accessibility access. For each app in the table, do these steps:

1. Select text, then press Shift twice.
2. Make sure that the note has the exact text. In a browser, make sure that the note is a link to the page with the text under it.
3. Make sure that the clipboard and the focus did not change.
4. Try an empty selection and a secure field. Make sure that no note appears outside a browser.
5. Repeat with Control-Option-Space.

| Application | Text selection | Empty selection | Secure field | Focus kept | Result |
| --- | --- | --- | --- | --- | --- |
| Safari | Pending | Pending | Pending | Pending | Pending |
| Chrome | Pending | Pending | Pending | Pending | Pending |
| TextEdit | Pending | Pending | Pending | Pending | Pending |
| Terminal | Pending | Pending | Pending | Pending | Pending |

Record the macOS version, the app version, and the permission state with each result. No row claims compatibility yet.

Automated keystrokes go directly to an app. They do not test the macOS hotkey path or the double Shift gesture.

## Paper Checks

1. Add a disposable folder with the + Folder tab. Make sure that the folder gets a tab after the fixed tabs, and that the tab lists its files.
2. Add, rename, and delete a file in Finder. Make sure that the list updates.
3. Press Command-P and type a part of a file name. Make sure that Return opens the file on the file paper.
4. Select a subfolder and press Return or Right Arrow. Make sure that the list shows the subfolder. Press Left Arrow and Command-[. Make sure that the list goes up and back.
5. Select New Folder in the command palette. Make sure that the folder shows on disk.
6. Select each tab. Make sure that the tab comes to the front and joins the paper. Turn on Reduce Motion. Make sure that the active tab does not slide.
7. Open a note, an article, and a file. Make sure that each paper opens right of the feed paper, 24 points lower than the last one. Close the first paper and open another item. Make sure that the new paper takes the free place. Open the note again. Make sure that its paper comes to the front.
8. Press Command-` several times. Make sure that the focus moves through every paper. Press Escape on a reader paper. Make sure that it closes.
9. Add two more folders. Make sure that their tabs take teal, rose, and clay in order. Select a swatch. Make sure that the tab takes the color. Make the feed paper short. Make sure that the folder tabs show one letter.
10. Leave several reader papers open, including an article in the Web tab and a browser paper, then quit Piper and open it again. Make sure that the feed paper restores its frame, its tab, its folder, its tab colors, and its open file, and that the open reader papers restore in their order, their frames, their views, their browser addresses, and the focus. Close one reader paper, restart again, and make sure that the closed paper does not return.
11. Drag each edge and each corner of the feed paper and of a reader paper. Make sure that the pointer shows the resize arrows, that the paper keeps its minimum size, and that the column of tabs stays on the feed paper. Drag the body text of an article. Make sure that the drag selects text and does not move the paper.
12. Double-click the header of a reader paper. Make sure that it fills the screen, and that a second double-click puts it back. Close the paper and open its item again. Make sure that the paper opens in its last frame.
13. Follow a Wiki link, then use Command-[ and Command-].
14. Switch Markdown and HTML files between Preview and Source in the tabs at the bottom of the paper. Make sure that Source shows their text, and that long lines wrap.
15. Open a JSON file, an image, and a PDF. Make sure that each one shows a preview.
16. Control-click the tab of the added folder and select Remove Folder. Make sure that its tab leaves the column. Make sure that the folder stays on disk.

## Editing Checks

1. Edit a Markdown file that has frontmatter.
2. Wait one second. Make sure that the byline shows Saved and that the file on disk has the edit.
3. Compare the file: the frontmatter and Wiki links must be unchanged.
4. Press Command-Z, Command-B, and Command-V in the editor. Make sure that each key edits the page, and that a pasted image saves in `<note name>.assets`.
5. Type Japanese text with the macOS input method. Make sure that the text is correct on disk.
6. Edit, then open another file within one second. Make sure that the first file has the edit.
7. Edit, then quit with Command-Q within one second. Make sure that the file has the edit.
8. Change the open file in another app. Make sure that the page shows the new text.
9. Edit, then change the file in another app before the save. Make sure that the bar shows, and that Keep Mine and Reload work.
10. Open a file with a footnote. Make sure that Preview shows the number and the note. Edit the note, and make sure that the file keeps `[^1]` and `[^1]: `.
11. Press Command-F and find a word.
12. Select text in a file. Select Highlight. Make sure that the file has the highlight. Select other text, then Capture. Make sure that Notes has a new note with the text.

## Reading Preference Checks

1. Open a Markdown file on the file paper. Open Settings > Reading.
2. Switch among Paper, Sepia, and Slate.
3. Change the font, the size, and the appearance. Make sure that Serif shows a serif font.
4. Make sure that an unsaved edit keeps its text and scroll position.
5. Select Reset to Defaults and make sure that the defaults return.
6. Switch the system appearance between Light and Dark. Make sure that the papers update.

## Link Reader Checks

1. Save the address of an article of Julia Evans as a link, and a note with text and two URLs.
2. Open each note. Make sure that the link opens in the Reader tab or the Web tab, and that the other note opens in the note editor.
3. Select the Web tab. Follow a link, then use Back and Forward.
4. Load a page that fails. Make sure that the paper shows the failure.
5. Select text in the Reader tab and select Capture in the selection bar. Make sure that a new note in Notes has the text.
6. Open an article of `https://antirez.com/rss` and select Web. Close the paper and open another article of the same feed. Make sure that it opens in the Web tab.

## Reading Checks

Before you start, allow Accessibility access. Do these steps in Safari and Chrome:

1. Open an article. Select one sentence, then press Shift twice.
2. Make sure that the toast shows Saved, the page title, and the reading time. Make sure that the browser keeps the focus.
3. Press Shift twice again on the same page. Make sure that the toast says Already Saved.
4. Open another page with no selection, then press Shift twice. Select Read Now. Make sure that the Reader tab shows the page.
5. Open a page behind a login, then press Shift twice. Open it in Piper. Make sure that the Reader tab shows its text.
6. Select Copy Bookmarklet in Settings > Capture. Add a bookmark with the copied script as its address. Select the bookmark on a page. Make sure that the page saves in Notes.

## Distribution Checks

1. Run `make release`.
2. Make sure that `notarytool` reports `Accepted`.
3. Make sure that `stapler` validates the DMG.
4. Make sure that Gatekeeper accepts the DMG.
5. Download the DMG on a clean Mac.
6. Install Piper in Applications.
7. Start Piper and allow Accessibility access.
8. Restart Piper and capture text from another app.

Record the macOS version and the SHA-256 checksum.

## Recorded Results

- On September 18, 2026, `make test` passed 220 tests with no failures on macOS 27.0 (26A428), Apple silicon.
- On the same date, `make build` completed. An isolated app copy displayed fictional captures, Markdown architecture notes, and Claude sessions for the README screenshots.
- These local checks do not cover selection shortcuts, Claude authentication, notarization of the current source, or installation on a clean Mac.

- Release 0.1.0 for Apple silicon passed Developer ID signature checks, notarization, stapling, and Gatekeeper on September 12, 2026. Artifact: `build/Piper_0.1.0_arm64.dmg`. SHA-256: `0f2e9a794ddc96971ad975fc7f748838cfa7d3f4961034d6d6f718af559f6917`.
- On the same date, Accessibility approval worked for the signed release and survived a replacement of the app.
- The global shortcut checks were skipped. The clean-Mac check is open.

- On September 22, 2026, `make release` passed the tests and built Piper 0.1.1 on macOS 27.0 (26A428), Apple silicon.
- Apple accepted the 0.1.1 DMG. Developer ID signature checks, stapling, and Gatekeeper passed. Artifact: `build/Piper_0.1.1_arm64.dmg`. SHA-256: `319cca3fc017ab6ce664343ba0c5d079cf744af0b394c53a0ba9270c18725d72`.
- Installation on a clean Mac remains unverified for 0.1.1.

- On December 18, 2026, `make release` passed the tests and built Piper 0.11.0 on macOS 27.3 (26C62), Apple silicon.
- Apple accepted the 0.11.0 DMG. Developer ID signature checks, stapling, and Gatekeeper passed. Artifact: `build/Piper_0.11.0_arm64.dmg`. SHA-256: `2d7d900fe82afe473be5b861187b8bb367e93c273d4cf372c78468edb76238b4`.
- Installation on a clean Mac and the manual checks in this page remain unverified for 0.11.0.
