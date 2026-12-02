# Piper

Piper is a native macOS application for capturing text. It saves selected text and clipboard entries as local notes on a paper that floats beside the application you work in. The same paper browses and edits a folder of files, such as a Markdown wiki.

Capture and browsing need no account, cloud service, telemetry, or network connection. Feeds connect only to the sites that you subscribe to, and to the home pages of the sites of your history that Sources checks. Notes stay in a local SQLite database. Wiki files stay on disk as they are. The web reader connects to the pages you open.

![The feed paper on Today with links in Continue Reading, their highlights, notes, a feed article, and a clipboard text, beside a fictional article with a highlight and a note in the Reader tab](docs/images/hero.jpg)

The screenshots use fictional articles, notes, and conversations in an isolated local database.

## Status

Piper is an early preview at version 0.1.1. Each release has a signed and notarized DMG for Apple silicon. To run the current source, build it with the steps in [Quick Start](#quick-start).

Selection capture works, but its compatibility across applications is unverified. The Markdown editor opens footnotes, link titles, and table alignment as read-only. Piper captures text only. The [capability status](docs/release/status.md) page records each feature and its evidence.

The [release checklist](docs/release/readiness.md) tracks the remaining acceptance and distribution checks.

## Download

1. Download `Piper_<version>_arm64.dmg` from the [latest release](https://github.com/sonnes/piper/releases/latest).
2. Open the DMG and drag Piper to Applications.
3. Open Piper from Applications.

The DMG requires macOS 14 or later on Apple silicon. On an Intel Mac, build Piper from source.

## Requirements

To build Piper from source, you need:

- macOS 15.6 or later
- Xcode 26 or later, for the macOS 26 SDK
- Make

The app that you build runs on macOS 14 or later.

## Quick Start

1. Clone the repository and build the app:

   ```sh
   git clone https://github.com/sonnes/piper.git
   cd piper
   make run
   ```

2. Type a note in the capture field of Today and press Return.
3. Copy text in another app. Select the text in the Clipboard part at the end of Today, then press K to keep it in Inbox.
4. Select a folder tab to browse the files of `~/Desktop/Wiki`.

To add another folder, select the dashed + Folder tab of the feed paper. To capture a selection with Shift pressed twice, allow Accessibility access first. See [Install Piper](docs/guides/install.md).

## Windows

| Window | Purpose |
| --- | --- |
| Feed paper | Tabs for Today, Agents, and each folder, with the list of the tab |
| Reader paper | Read or edit one capture, article, file, or session |
| Note editor | Edit one capture in a separate window with Save |
| Settings | Folders, the capture shortcut, and reading preferences |

Command-1 shows the feed paper on Today, with the cursor in the capture field. Command-0 shows the feed paper and the open reader papers.

The papers use Fraunces for titles, Noto Sans for the interface, and an indigo accent. They follow the system appearance.

The feed paper has a tab for Today, your agent sessions, and each folder. [Today](docs/guides/capture.md#today) lists your notes, your links to read later, the new posts of your feeds, and your clipboard texts in one list. Each row has Keep, Done, File, and Send. A row opens on a reader paper, to the right of the feed paper. [Sources](docs/guides/feeds.md) holds your RSS subscriptions, an On/Off switch for each one in Today, and the sites of your browser history that have a feed.

![Feeds · Sources with fictional feeds, their site icons, and their In Today switches, beside a fictional article in the Reader tab](docs/images/feeds.png)

![The tab of a fictional Field Notes folder, beside a reading journal from that folder in the editor](docs/images/folder-file.png)

## Highlights And Notes

The Reader tab shows the text of an article with its images, videos, code blocks, and tables. Highlights show in the text, and your notes show beside them. The Notes tab collects the summary, the highlights, and the notes of the article. Piper opens each site in the tab that you chose last for it.

![Close-up of the Reader tab with colored highlights, a note under a highlight, and a figure of a fictional article](docs/images/reader-highlights.png)

![Close-up of the Notes tab with a summary, the highlighted quotes, and the notes on them](docs/images/article-notes.png)

See [Highlight and ask in the Reader tab](docs/guides/browse.md#highlight-and-ask-in-the-reader-tab) for the controls.

## Claude Sessions

Piper talks to Claude Code in a session card beside the open file or capture. The next message takes the file or the link on the screen as context, and `@` adds other files and captures. The card shows tool activity, permission requests, and questions. Claude Code requires a separate installation and authentication. Text that you send to Claude leaves local storage for processing through Claude Code.

See [Work with agents](docs/guides/claude.md) for setup, ACP agents, and permission controls.

![The Agents tab beside a fictional Claude Code session about an article, with the link of the article as context of the first message](docs/images/claude-session.png)

## Documentation

- [Documentation overview](docs/README.md)
- [Capture notes](docs/guides/capture.md)
- [Browse and edit files](docs/guides/browse.md)
- [Keyboard shortcuts](docs/guides/shortcuts.md)
- [Architecture](docs/internals/architecture.md)

## Development

| Command | Result |
| --- | --- |
| `make build` | Build and sign the local application bundle |
| `make run` | Build and open the application |
| `make test` | Run the Swift test suite |
| `make release` | Test, build, sign, notarize, and validate a DMG for the architecture of the build Mac |

`make release` reads Developer ID credentials from a local `.envrc` file, which Git ignores. [Build a signed release](docs/guides/install.md#build-a-signed-release) lists the variables.

`Sources/Modules/` holds the model modules, and `Sources/Piper/` holds the application. `Sources/CSQLite/` exposes system SQLite. Each module has a test target in `Tests/`. See [Architecture](docs/internals/architecture.md) and [Coding guidelines](docs/internals/coding-guidelines.md).

`Resources/AppIcon.png` is the icon master. The build creates `Resources/Piper.icns` and bundles the fonts, the bird mark, and the licenses.

## License

Piper is licensed under the [Apache License 2.0](LICENSE).

The application bundles the components below. Their license texts are in [`Licenses/`](Licenses/) and ship inside the application bundle.

| Component | License |
| --- | --- |
| [Yams](https://github.com/jpsim/Yams) | MIT |
| [libyaml](https://github.com/yaml/libyaml), vendored in Yams | MIT |
| [Hubble.md](https://github.com/bholmesdev/hubble.md), the Markdown editor | MIT |
| The packages of the editor page, such as Tiptap, ProseMirror, React, and remark. `Licenses/Editor.txt` lists each one. | MIT, ISC, Apache 2.0, and others |
| [IBM Plex Mono](https://github.com/IBM/plex) | SIL Open Font License 1.1 |
| [Fraunces](https://github.com/undercasetype/Fraunces), the paper titles | SIL Open Font License 1.1 |
| [Noto Sans](https://github.com/notofonts/latin-greek-cyrillic), the paper interface | SIL Open Font License 1.1 |

## Attribution

The initial idea for Piper came from [Copper](https://shadcn.com/copper) by shadcn.

Piper adapts its coding guidelines, window architecture, and interface values from [NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire), by Brent Simmons and the NetNewsWire contributors. NetNewsWire is Copyright (c) 2002-2025 Brent Simmons and uses the MIT license. Piper ships no NetNewsWire code. The license text is in [`Licenses/NetNewsWire.txt`](Licenses/NetNewsWire.txt).
