---
name: piper-qa
description: Test a Piper build in the real app with agent-desktop, while the user keeps working in other apps. Builds a copy of Piper named PiperQA with its own bundle identifier, home folder, and folder of files, starts it in QA mode so that it never takes focus, then drives it through the accessibility tree and checks the result on disk and in screenshots. Use when the user says "test in the app", "check it in the app", "QA this", "try it in the built app", or "/piper-qa", when a change touches the UI of Piper, or when docs/release/validate.md lists manual checks for a change.
---

# Piper QA

Test Piper changes in a separate copy of the app. PiperQA has the bundle identifier `com.piper.qa`, its own home folder, and its own folder of files. The real Piper, its preferences, and its database do not change.

PiperQA starts in QA mode (`-PiperQA YES`). In QA mode, Piper opens the main window at launch and never becomes the active app. The user keeps the focus during the whole test. QA mode is in debug builds of the `qa-hooks` branch and of each branch that contains it. See "QA Mode" in `docs/internals/architecture.md`.

Run `qa.sh` from this skill folder. The data goes to `/tmp/piper-qa`. To use a different folder, set `QA`.

## Before You Start

1. If you did not use agent-desktop in this session, load the `agent-desktop` and `agent-desktop-macos` skills.
2. Run `agent-desktop status`. Make sure that `accessibility` and `screen_recording` are `granted`.
3. Write the files for the test into `/tmp/piper-qa/folder`. If the folder is empty, `qa.sh start` adds two sample notes.

To start with a clean folder, remove `/tmp/piper-qa/folder` before you start PiperQA.

## Start PiperQA

Run `qa.sh start <repo-dir>`. Use the worktree of the change, for example `.project/changes/<change>/wkt/piper`.

The command builds the app, quits an earlier PiperQA, and removes the `com.piper.qa` preferences. Then it starts PiperQA in the background and waits for the main window.

If the command stops with "no main window", the branch does not contain `qa-hooks`. Tell the user. Do not test that build with keys or with `--headed`, because they take focus.

To retake the README images (`hero.jpg`, `feeds.png`, `folder-file.png`, and `claude-session.png` in `docs/images`), run `readme-images/readme-images.sh <repo-dir>` in place of `qa.sh start`. The script builds PiperQA and writes the fictional data of `readme-images/fixture.py`: feeds, notes, a Claude Code session, and a Field Notes folder with a reading journal. It also starts the proxy and the image server for the fictional hosts, and keeps the frames of the papers. For every image except `hero.jpg`, start the script with `FEED_HEIGHT=740`, so that the feed paper and the reader paper have the same height.

After a new `hero.jpg`, run `readme-images/social.sh <repo-dir>` to render `docs/images/og-image.png` and `docs/images/social-preview.png` again from it.

## Drive The App

For each action, do these steps:

1. Find the element with `agent-desktop find --app PiperQA --role <role> --name <name>`. Take its `ref_id`.
2. Act on the ref with `click`, `focus`, `select`, `toggle`, or `expand`.
3. Read the result from a source that the action does not report itself.

To edit the open file, run `qa.sh type <text>`. The command inserts the text at the end of the file through the editor page. For other edits, run `qa.sh js <body>` with the body of an async function, for example `qa.sh js 'return window.piperErrors'`. The command prints the return value as JSON.

Use one of these sources for the check:

- The file on disk, with `cat`. This is the best check for an edit.
- The value of the element, with `agent-desktop find --app PiperQA --role textfield`.
- A screenshot. Run `qa.sh shot <name>`, then read `/tmp/piper-qa/<name>.png`.

Do not trust the status in the JSON output of an action. A click on a file row returns `ACTION_FAILED` with "effect could not be verified", but the file opens.

Use `agent-desktop wait --text <text> --app PiperQA` to wait for a change. Use `sleep` only when no text or window changes.

## Checks That Need The User

macOS sends keys only to the active app. Thus these checks do not work in QA mode:

- Key presses and shortcuts, such as Command-K, Command-B, Command-F, and Command-Z.
- The command palette, because it closes when it loses key focus.
- Japanese input and other input methods.
- Paste and other clipboard checks. The clipboard is shared with the user, and Piper records each clipboard change.

Do not do these checks with `press`, `--headed`, or the clipboard. List them for the user in the summary of the change.

## Facts About Piper

- A menu does not open in QA mode, because PiperQA is not the active app. This includes a SwiftUI `Menu` and an `NSMenuToolbarItem`. `click` and `expand` on the menu button fail. Put each menu item on the list of checks for the user.
- A WebKit page, such as the Reader tab or the Web tab, can show blank in `qa.sh shot` while the page is loaded. To check the text, run `agent-desktop find --app PiperQA --role webarea`, then find a heading or a text inside it.
- `agent-desktop select` needs a value argument. To select a row in a list, use `click` on the ref of the row.
- To test feeds with no real data, serve fictional files with `python3 -I -m http.server` on `127.0.0.1`. Sources accepts a local address. The history scan drops private hosts, so give the fake history public hosts.
- To show a fictional host such as `fieldnotes.example.com` in the Reader tab or the Web tab, start PiperQA with `-PiperQAProxy 127.0.0.1:<port>`. Serve a local proxy on that port that answers `CONNECT <host>:80` and serves the page for the `Host` header. Give each image an address on `127.0.0.1`, because the Reader page does not use the proxy.
- PiperQA reads browser history from `$QA/home/Library`, because `CFFIXED_USER_HOME` changes the home folder. It scans at launch and then each hour, and reads only the default browser of the Mac. Put the fake history in the place of that browser. For Safari, write `$QA/home/Library/Safari/History.db` with the tables `history_items(id, url)` and `history_visits(history_item, title, visit_time)`. The times are seconds from 2001-01-01. To see the state with no access, run `chmod 000` on the fake file.
- A scan sends requests to the home page and the feed of each site. To send none to a fictional host, write the row of the site in `suggestions` with `checked_at` set to now, and the row of its feed in `feeds` with the mode `suggested` and a `next_fetch` in the future.

- On `main`, the editor is a native text view. The file changes on disk only after Command-S or Save.
- The web editor (a `WKWebView`) saves automatically. Headless `agent-desktop type` does not change it: use `qa.sh type`.
- On the `web-editor` branch, a switch to a second file blanks the editor page. The fix is on the `main-window` branch.
- `NSLog` lines from PiperQA do not show in `log show`. To trace the app, write to a file in `/tmp`.
- `agent-desktop click` takes only a ref. With `--app`, it stops with `INVALID_ARGS`.
- To add notes, feeds, or sessions before a test, start and stop PiperQA once. Then write rows to the `notes`, `feeds`, `articles`, `statuses`, `suggestions`, and `sessions` tables of `$QA/home/Library/Application Support/Piper/piper.sqlite`. Dates in the columns are seconds from 1970. The `data` JSON of a session uses seconds from 2001-01-01. `readme-images/fixture.py` shows each table. A later `qa.sh start` keeps this database.
- agent-desktop can lose a PiperQA window with "exists but is not exposed through accessibility" or "window inventory did not stabilize". If a relaunch does not help, render the view from a temporary test in an `NSHostingView`, in light and dark. Do not call `SiteScan.start()` or `scan()` in the test, unless you give `SiteScan` its own `library` and `defaultBrowser`. Otherwise it reads the real browser history of the user.
- In QA mode, Piper records no selections of the user.
- PiperQA restores the frame of each paper from the `readerFrames` default of `com.piper.qa`: JSON with `feed` and `entries` (`key` such as `note:<UUID>` or `article:<id>`, and `frame` such as `{{620, 500}, {760, 860}}`). Write it with `defaults write com.piper.qa readerFrames -data <hex>` while PiperQA is stopped. `qa.sh start` deletes the defaults, so start PiperQA with `open` and the arguments of `qa.sh start` to keep the frames.
- For an image of two papers, take the feed paper with the `shot` command and the reader paper with `agent-desktop screenshot --window-id`. Then put both on a canvas of the desk color (`rgb(244,244,245)`) with `magick`. The `shot` image has an opaque desk background, and the reader image has a clear background with its shadow.
- To check the Inbox list without key focus, post the `shot <path>` QA command. PiperQA draws the feed paper window into a PNG file. This command also works while the screen is locked.
- `qa.sh` has no command for the `com.piper.qa.do` notification (`key`, `capture`, `focus`, `open`, `shot`). To post it, compile a small Swift tool that calls `DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.piper.qa.do"), object: <command>, userInfo: nil, deliverImmediately: true)`.
- `agent-desktop set-value` on the capture field of Today (role `textfield`, name "New note text") types a draft without focus, also with several lines.
- After the `capture` command, the capture field has the focus, so `key esc` goes through the Escape handling of the capture field, not the key table of the window.
- `qa.sh type` inserts the whole string at once, so Tiptap input rules do not run. To test an input rule, call `handleTextInput` for each character in `qa.sh js`. Place the caret with `editor.commands.setTextSelection`.

## Stop And Record

1. Run `qa.sh stop`. It quits PiperQA and removes the screenshots.
2. In the `summary.md` of the change, write what you checked in the app and the date. Use this form: "Checked in the app on <date> with agent-desktop: <checks>."
3. Write the checks that you did not do in the same place.
4. If you learned a new fact about Piper or agent-desktop, add it to "Facts About Piper" in this skill.

## Limits

- Do not use `--headed`, `focus-window`, or `launch` on PiperQA. They make PiperQA the active app. A `press` without `--headed` fails in QA mode.
- Do not test against the real Piper (`com.piper`) or against a real folder of the user.
- Do not take screenshots of the whole screen. They show the private content of other apps. `qa.sh shot` captures only a PiperQA window.
- Do not click at screen coordinates with `osascript`. Coordinates change when a window moves. Use refs from agent-desktop.
- Do not keep screenshots or snapshots in a commit. They can contain private content.
