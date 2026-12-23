# Piper

Piper is a native macOS application for capturing text. It saves selected text and links as local notes on a paper that floats beside the application you work in. The same paper browses and edits a folder of files, such as a Markdown wiki.

Capture and browsing need no account, cloud service, telemetry, or network connection. Feeds connect to the sites that you subscribe to. With Use Browser History on, Piper also connects to the home pages of the sites that you read in your default browser, and to the feeds of those sites. The history stays on your Mac. Notes stay in a local SQLite database. Wiki files stay on disk as they are. The web reader connects to the pages you open.

![The feed paper on Today with a fictional link in Current Reading and unread feed posts, beside the article of the link in the Reader tab](docs/images/hero.jpg)

The screenshots use fictional feeds, articles, notes, and conversations in an isolated local database.

## Status

Piper is an early preview at version 0.11.0. Each release has a signed and notarized DMG for Apple silicon. To run the current source, build it with the steps in [Quick Start](#quick-start).

Selection capture works, but its compatibility across applications is unverified. The Markdown editor opens link titles and table alignment as read-only. Piper captures text only. The [capability status](docs/release/status.md) page records each feature and its evidence.

The [release checklist](docs/release/readiness.md) tracks the remaining acceptance and distribution checks.

## Download

1. Download `Piper_<version>_arm64.dmg` from the [latest release](https://github.com/sonnes/piper/releases/latest).
2. Open the DMG and drag Piper to Applications.
3. Open Piper from Applications.

The 0.11.0 DMG requires macOS 26 or later on Apple silicon. On an Intel Mac, build Piper from source.

## Requirements

To build Piper from source, you need:

- macOS 15.6 or later
- Xcode 26 or later, for the macOS 26 SDK
- Make

The app that you build runs on macOS 26 or later.

## Quick Start

1. Clone the repository and build the app:

   ```sh
   git clone https://github.com/sonnes/piper.git
   cd piper
   make run
   ```

2. Type a note in the capture field of Today and press Return. The note goes to Notes.
3. Select the Feeds tab, then select the plus button to add a site or a feed.
4. Select a folder tab to browse the files of `~/Desktop/Wiki`.

To add another folder, select the dashed + Folder tab of the feed paper. To capture a selection with Shift pressed twice, allow Accessibility access first. See [Install Piper](docs/guides/install.md).

## Windows

| Window | Purpose |
| --- | --- |
| Feed paper | Tabs for Today, Notes, Feeds, Agents, and each folder, with the list of the tab |
| Reader paper | Read or edit one note, link, article, file, or session |
| Note editor | Edit one note in a separate window |
| Settings | General, Capture, Reading, AI, and Feeds |

Command-N shows the feed paper with the cursor in the capture field. Command-1, Command-2, and Command-3 show Today, Notes, and Feeds. Command-0 shows the feed paper and the open reader papers.

The papers use Fraunces for titles, Noto Sans for the interface, and an indigo accent. They follow the system appearance.

The feed paper has a tab for Today, Notes, Feeds, your agent sessions, and each folder. [Today](docs/guides/capture.md#today) shows the papers on your desk, the recent unread posts of your feeds, and a few posts of sites that you read but do not subscribe to. Notes holds your notes and saved links in folders. A row opens on a reader paper, to the right of the feed paper. [Feeds](docs/guides/feeds.md) lists Unread, Favorites, Recently Read, and your Subscriptions. Recently Read shows the pages that you read in your default browser in the last 7 days. The plus button opens Add Feed, which finds the feeds of a site and imports OPML files.

![The Feeds folder with Unread, Favorites, and fictional Subscriptions with their site icons, beside a fictional article in the Reader tab](docs/images/feeds.png)

![The Reading folder in the tab of a fictional Field Notes folder, beside a reading journal from that folder in the editor](docs/images/folder-file.png)

## Read Articles

The Reader tab shows the text of an article with its images, videos, code blocks, and tables. The Web tab shows the original page. Piper opens each site in the tab that you chose last for it. To save a passage as a new note, select it in the Reader tab, then select Capture. In a Markdown file, the selection bar also highlights and formats the text.

See [Capture in the Reader tab](docs/guides/browse.md#capture-in-the-reader-tab) and [Highlight and capture in a file](docs/guides/browse.md#highlight-and-capture-in-a-file).

## Claude Sessions

Piper talks to Claude Code in a session card beside the open file, note, or article. The next message takes the file, the note, or the link on the screen as context, and `@` adds other files and notes. The card shows tool activity, permission requests, and questions. Claude Code requires a separate installation and authentication. Text that you send to Claude leaves local storage for processing through Claude Code.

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
