---
title: "Work With Agents"
summary: "Talk to Claude Code or an ACP agent in a folder, answer its requests, and send notes to the skills of a folder"
read_when:
  - Talking to an agent about the file on the screen
  - Choosing the agent, the model, or the mode of a session
  - Adding Gemini CLI, OpenCode, or another ACP agent
  - Allowing or denying a tool call of an agent
  - Finding an earlier session
  - Sending a link or a note to a folder
  - Running a folder skill from the composer
  - Setting up Claude Code for a folder
  - Reading why a session failed
---

# Work With Agents

Piper runs an agent in one of your folders. The agent is Claude Code, or a command that speaks the Agent Client Protocol (ACP), such as Gemini CLI or OpenCode. You can talk to an agent in a session, or send a note to a skill of the folder.

A session is a conversation with one agent in one folder. Piper shows each message, each tool call, and each result in a transcript. A skill run is also a session, so you can answer the agent after the skill ends.

A skill always runs in Claude Code. The folder decides what a skill does. For example, the `/capture` skill of a wiki can archive a web page and write a source file.

Piper holds no logic for any skill. It reads each `.claude/skills/<name>/SKILL.md` file in the folder. The `name`, `description`, and `argument-hint` keys of that file become an action in Piper.

## Prepare A Folder

1. Install Claude Code, and sign in once in Terminal.
2. Add the folder to Piper. See [Browse and edit files](browse.md#add-a-folder).
3. Make sure that the folder has at least one skill in `.claude/skills`.
4. Open Settings > AI.
5. Make sure that the Claude Code row shows a green dot and the path of the `claude` command.

If the row shows "Not found", select Choose and select the `claude` command. Piper looks in `~/.local/bin`, `~/.claude/local`, `/opt/homebrew/bin`, and `/usr/local/bin`.

Claude Code uses Sonnet by default. To change the default, select a model in Settings > AI > Claude Code > Model. Claude Code Default uses the model in your Claude Code settings. A session can use another model. See [Choose the agent, the model, and the mode](#choose-the-agent-the-model-and-the-mode).

A folder with skills shows in Settings > AI with a switch. If you turn the switch off, Piper does not use that folder for Send, Send to Agent, Control-Option-W, or the `/` commands.

## Choose The Default Skills

Each folder has one default skill for links and one for text. A note is a link when its whole text is one HTTP or HTTPS URL.

- A link runs `/capture` if the folder has it.
- Text runs `/new` if the folder has it.

To change a default, select a skill in Links run or Text runs in Settings > AI. These skills run from the Send button of a capture toast and from Control-Option-W. If you select Nothing, the toast shows no Send button for that kind of note, and Control-Option-W saves the clipboard to Notes and shows an error. Send to Agent and the `/` commands do not use the default skills.

The folder that you used last is the default folder. The Send button of a capture toast names it, for example "Send to wiki".

## Talk To An Agent In A Session

1. Open a file, a note, or an article on a reader paper.
2. Press Option-Command-C, or select the pill in the bottom right corner of the paper. The session card opens. A chip over the message field names the file, the note, or the link on the screen.
3. Type a message.
4. Press Return.

The card works in the folder of the open file. For a note or an article, the card works in the default folder. See [Choose the default skills](#choose-the-default-skills).

The card shows the session that you chose last, if it works in the same folder. Otherwise the card starts a new session. The title menu lists the newest sessions of the folder.

The session card floats over the bottom right corner of the reader paper with the focus, so the page stays on the screen beside it. On a narrow paper, the card fits the paper width and sits above the tabs. To change its height, drag its top edge. To close it, press Escape, select the down arrow, or press Option-Command-C again. The card collapses to the pill.

The pill shows the state of the session:

| Pill | State |
| --- | --- |
| Ask about this page | No session, or a draft |
| A spinner and the last step | The agent works |
| An orange pill with Needs you | A request waits for your answer |
| Done and a file name | The last turn wrote that file |
| Failed and the reason | The last turn stopped |

### Pop Out The Session Card

Select Pop Out in the header of the card. The card moves to a panel of its own. The panel floats over every app, on every Space, so you can read in another app and ask at the same time. The panel does not make Piper the active app.

To return the card to the reader paper, select Dock in the Paper. To close the panel, select its close button. The card collapses to the pill. While the panel is open, Option-Command-C brings it to the front. Piper keeps the size and the place of the panel, and it opens the panel again after a restart.

The first message starts a session.

### Attach Context

The item on the screen is the open file, the link of an open article or saved link, or the text of the open note. A chip over the message field shows it.

- An indigo chip goes with the next message. To send the message without it, select the x on the chip.
- After a message takes the item, the chip turns gray. The session has the item, so later messages do not send it again.
- To send a gray item again, select the chip. It turns indigo.
- When you open another file, note, or article, the chip changes to it. The chip is indigo if the session does not have the item yet.

To add more items, type `@`. The list shows the item on the screen, the files of the session folder, and your notes. Type a part of a name to filter the list. Tab or Return adds the item. The mention shows in indigo in the text, and an indigo chip shows over the field. To remove a mention, delete its text or select the x on its chip.

Each item goes after the text of the message, as a `Context file:`, `Context link:`, or `Context note:` line. A skill takes the item as its argument, for example `/verify <path>`. If the text already holds the path or the address, Piper does not add it again.

In the message field:

- Shift-Return adds a new line.
- A `/` at the start lists the commands available in the session. Tab or Return puts the command in the message.
- Before the session starts, the list shows folder skills. After the agent starts, the list also includes its supported built-in commands.
- An `@` lists the items that you can attach. See [Attach context](#attach-context).

While the agent works, Stop replaces the Send button. Stop ends the turn. Your next message continues the same session.

To start another session, select New Session (the pencil icon). The title menu of the card lists the sessions of the folder.

### Find A Session

When a session exists, the feed paper shows the Agents tab. The number on the tab counts the sessions that wait for you.

1. Select the Agents tab. The list shows every session, with the newest change first.
2. Select a session, then click it again or press Return.

The session opens on a reader paper with the transcript and a message field. To start a new session in the default folder, select New Session (the pencil icon) in the header.

Under the title of each session, the row shows its state and its folder:

| State | Meaning |
| --- | --- |
| Waiting | Two sessions are in a turn. This turn starts when one ends. |
| Running | The agent works on a turn. |
| Needs you | A request waits for your answer. |
| Done | The last turn ended. |
| Failed | The last turn stopped. |

The sparkles symbol of a session is indigo while the session has a turn that you have not read.

To delete a session, Control-click it and select Delete Session.

### Run A Command In A Follow-Up

1. Type `/compact` in the message field of an existing session.
2. If the completion list is open, press Tab to complete the command.
3. Add optional instructions, such as `keep the implementation decisions`.
4. Press Return to send the command.

Claude Code compacts the conversation in the same session. The transcript shows confirmation, or the reason that compaction did not run.

The list uses the commands reported by the installed Claude Code version. Commands that need an interactive terminal do not appear.
The `/compact`, `/clear`, `/context`, and `/usage` commands receive no context items. Other commands and skills receive them.

### Continue An Old Session

The agent process of a session stays open between turns, until you stop the turn or quit Piper. Each open session uses memory for its process. After a failure or a restart of Piper, your next message starts a new process that resumes the session. Claude Code also starts a new process after Stop, and after a change of the model or the mode. The agent keeps the earlier conversation.

## Choose The Agent, The Model, And The Mode

The footer of the composer has these menus:

- The agent menu lists Claude Code and each ACP agent in Settings > AI. A session keeps its agent after the first message.
- The model menu lists the models of the agent.
- The mode menu lists the modes of the agent, for example Plan.

A change of the model or the mode applies to the next turn. Before the first message, an ACP agent shows its name only. Its model and mode menus show after the agent starts.

Claude Code takes a new model or mode when its next process starts. Piper ends the idle process, and the next message resumes the session with `--resume`. An ACP agent takes the change at once.

A new session uses the agent in Settings > AI > Defaults > New Sessions. A skill run always uses Claude Code, with the model and the permissions in Settings > AI > Claude Code.

## Allow The Tools That An Agent Uses

If an agent wants a tool that its mode does not allow, a drawer opens over the message field. The session waits for your answer, and its badge shows Needs you. The transcript shows one line for the request.

The drawer title names the request, for example "Waiting for your approval: run a command" or "Waiting for your approval: change a file". The transcript line shows the same text. The drawer shows the command or the path. For an edit, it also shows the lines that the edit changes, if the agent sends them. Claude Code always sends them. If more than one request waits, the drawer shows the count.

The buttons come from the agent. Claude Code shows these buttons:

- Allow Once runs this tool call.
- Always in <folder> runs this tool call and adds an allow rule to `.claude/settings.local.json` in the folder. Later calls of the same kind run with no request.
- Deny stops this tool call. Claude Code reads that you denied it and continues without it.

An ACP agent names its own buttons, for example Allow, Always Allow, and Reject.

The pointer over Always in <folder> shows the rule, for example `Bash(python3:*)` or `WebFetch(domain:jvns.ca)`. Claude Code reads the rules in this file for that folder only. If Piper cannot read the file, Always runs the tool call, shows an error, and does not change the file. An ACP agent keeps its own record of an Always answer.

Claude Code can also ask a question with choices. The question shows in the drawer. Select a choice for each question, then select Answer.

If you type a message while a request waits, Piper denies the request. Claude Code reads your message as the reason and continues the same turn. An ACP agent gets your message as the next turn.

For Claude Code, the mode menu and Settings > AI > Claude Code > Permissions have these values:

| Value | When a tool call opens the drawer |
| --- | --- |
| Auto | Claude Code allows the tool calls that it finds safe. Risky calls open the drawer. This is the default. |
| Edit Files Only | File edits run with no request. Other tools open the drawer. |
| Ask Every Time | Each tool call that the folder settings do not allow opens the drawer. |
| Plan | Claude Code reads files and writes a plan. It edits no file. |
| Allow Every Tool | No tool call opens the drawer, including shell commands. |

Auto needs Sonnet or Opus.

To avoid a request for a tool, add an allow rule to `.claude/settings.json` in the folder. For example, a wiki skill that fetches pages and runs Python scripts needs rules like these:

```json
{
  "permissions": {
    "allow": ["WebFetch", "Bash(python3 .claude/scripts/*)"]
  }
}
```

If a turn ends while a request waits, the request changes to Denied.

CAUTION: Allow Every Tool lets Claude Code run any shell command in the folder. Use it only with skills that you trust.

## Add An ACP Agent

1. Install the agent, and sign in once in Terminal.
2. Open Settings > AI.
3. Select Add ACP Agent, then select the agent. If the agent is not in the menu, select Other.
4. Make sure that the command and the arguments are correct.
5. Select Add.

The menu has these agents:

| Agent | Command |
| --- | --- |
| Gemini CLI | `gemini --experimental-acp` |
| OpenCode | `opencode acp` |
| Codex | `codex-acp`, the Codex adapter for ACP. Install it first. |

Piper starts the command in the folder of each session, through your login shell. The command can be a name on your PATH, or a full path.

The dot on each agent row shows its health:

| Dot | Meaning |
| --- | --- |
| Green | The agent answered. For Claude Code, you are signed in. |
| Amber | The agent runs, but you must sign in. |
| Red | The command did not start, or it did not answer in 10 seconds. |
| Grey | Piper checks the agent. |

Piper checks each agent when you open Settings > AI. To check again, select Check Again.

An ACP agent uses its own tools. Piper gives it no file system and no terminal. The skills in `.claude/skills` run in Claude Code only.

If Piper cannot read the stored list of agents, it shows an error and does not change the list. An agent that you add then lasts until you quit Piper.

To remove an agent, select Remove on its row. A session of a removed agent fails at its next message. Its agent menu shows Missing Agent, and its message field says that the agent was removed.

## Send A Note

- To send a note, select the Send to Agent button (a paper plane) on its row, or Send to Agent in its context menu.
- An article goes as its link. A file on disk goes as its path.

Send to Agent opens a draft session in the default folder, with the text of the row in the message field. If no folder has skills, the session starts in the active folder. Edit the text or add instructions, then press Return or select Send.

Claude Code starts only after you send the draft. The original note stays unchanged. Unsent drafts last until you quit Piper.

## Send From Another App

- Copy a link or text, then press Control-Option-W. Piper saves the clipboard text as a note in Notes and opens a draft with the default skill of the default folder. If a note already has the same text, Piper uses that note.
- The menu bar icon has the same action as Send Clipboard to <folder>.
- After a selection capture in an app that does not show a web page, the toast shows a Send to <folder> button for 6 seconds. It opens a draft with the default skill.

Control-Option-W works only while a folder has skills. Piper reads the clipboard only when you use this action.

If another app holds Control-Option-W, Piper shows an error once. Use the menu bar icon instead.

## Run A Skill From The Composer

1. Type `/` in the capture field of Today or Notes.
2. Select a skill in the list, or type more letters of its name.
3. Press Tab or Return to put the skill in the composer.
4. Type the argument, for example a URL.
5. Press Return.

Piper saves the argument as a note in Notes and starts a session with the skill. A skill with no argument hint runs when you press Return in the list. The note text of that session is the command, for example `/stale`.

In the list, Up and Down move the highlight, and Escape clears the command. The hint in the capture field names the skill and the folder that Return runs.

If no folder has a skill with the typed name, Return saves the text as a normal note.

## Read The Result

The Agents tab lists each session with its state. A skill run that you start from the capture field shows there too. Open the session on a reader paper to read the transcript, to answer a request, or to send another message. On the paper of a file or a note, the pill of the session card shows the state of its session.

The transcript shows:

- Your messages, with their context items under them.
- The messages of the agent.
- In a finished turn, one line for its tool calls, for example "Worked for 1m 12s · 4 reads, 2 edits". Select the line to show one row for each tool call.
- In a turn that runs, one row for each tool call. A checkmark marks a finished call, and an x marks a failed call. Select the row to see the start of the result.
- The lines that an edit removes and adds.
- A line at the end of each turn with the time and the cost. An agent that reports no cost shows the time only.

Open on a tool row opens the Markdown file that the call wrote. Under the transcript, a menu lists every file that the session changed, and the total cost shows at the right.

A turn stops after 10 minutes. The time that a request waits for you does not count. If you quit Piper during a turn, Piper asks first, then stops the turn. A stopped turn can leave some changed files in the folder. After you open Piper again, the session shows "Piper quit before the turn finished." Send a message to continue it.

If Piper cannot read a stored session, it shows an error and does not show the session. The session stays in the database.

Piper does not commit changes. A hook in the folder can commit them.
