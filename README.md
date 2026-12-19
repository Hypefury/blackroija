# blackroija

A small floating Mac window that lists your open Claude Code sessions (the Code tab of the Claude desktop app). It shows which sessions are working, which need you, and which are stuck, plus your open PRs. Keep it in a corner of your screen and work on one session at a time, knowing the others are fine.

It only reads files on your Mac and GitHub. It never sends anything to a session or changes a PR.

## Why use it instead of the sidebar?

The Claude desktop app's sidebar groups your sessions by project, so checking on all of them means moving from one project to the next, and it keeps every old session in view. blackroija puts all of it in one place:

- **One list, sorted by what needs you.** Stuck sessions come first, then the ones waiting on you, then the ones still working. Inside each section they're grouped by repo, newest reply first. You see in one glance where to go next.
- **Everything you need on the row.** The title, how long it's been idle and its open PRs.
- **Always in sight.** It floats above your other windows, so you never switch to the Claude app just to check.
- **Only what's recent.** Sessions idle for over a week of your work are hidden and counted at the bottom, so the list stays short. Days you didn't open a session don't count, so nothing disappears while you're away.
- **Quiet.** No notifications, no badges. You look when you want to.

To start or archive a session, or to find an older one, use the app's own sidebar.

<img src="docs/overview.png" alt="The blackroija window: one stuck session, five that need you, three working and one waiting" width="446">

The screenshots here use made-up sessions and PRs.

## What you see

Sessions are sorted into sections. Inside each section they're grouped by repo (named after its folder), and the session with the newest reply comes first:

- **Stuck** (orange): the session stopped mid-turn (for example after a connection error), or it's idle while one of its PRs has failing checks or conflicts. A short line says which.
- **Needs you**: the session is idle and waiting on you. A red dot means it's blocked until you answer: a question card, a plan to approve, an "Allow / Deny" prompt, or something the session marked as blocking. A session that says it's done stays here until you archive it.
- **Working** (green dot): Claude is mid-turn, or something it started is still running: a helper agent, a background job, or a watch on CI or a review bot. A background command that has printed nothing for 15 minutes, like a server left on for you to try, doesn't count: the session goes under Needs you, or under Waiting if its reply says it waits on that command.
- **Waiting** (dimmed): idle, but only waiting on CI, another PR, or a session it started that's still working. While a session it started works, it waits here even if it asked you something, since that session will say what it needs when its turn ends. A question card or an "Allow / Deny" prompt still puts it under Needs you.
- Sessions idle since before your last 7 working days are only counted, at the bottom. A working day is a day you opened a session; scheduled runs nobody opened don't count. Days you were away don't count either.
- Sessions with the same title in a section, like a check scheduled to run every day, share one row: the newest run, with "×6" for how many there are. Click "×6" to list the older runs under it. When one of the runs is blocked on your answer, the row shows that one instead, with its red dot. A session with a PR keeps its own row.

<p>
  <img src="docs/stuck.png" alt="Three stuck sessions on top, each with a line saying why" width="400" align="top">
  <img src="docs/all-quiet.png" alt="Nothing needs you: four sessions working and three waiting on checks" width="400" align="top">
</p>

Click a row to open the session, or click a PR number to open it on GitHub.

Right-click a row to snooze it for an hour, three hours, until tomorrow or Monday at 8:00, or until a time you type, like "monday 8am", "sat" or "in 2 hours": the dialog shows the date and time it read before you confirm. A day with no time means 8:00. A snoozed session leaves the list until then, or sooner if it replies again. Snoozing a row of repeated runs snoozes them all; a new run still shows. Snoozed sessions are counted under **Snoozed**, folded: click it to list them with their time, and right-click one to wake it now. Snoozes are kept in `~/Library/Application Support/blackroija/snoozed.json`.

Right-click a session under Needs you or Stuck and choose **Move to Waiting** when it doesn't need you yet. It stays under Waiting until it does something new. **Undo Move to Waiting** in the same menu brings it back.

Right-click a project's name to snooze the whole project the same way. Its sessions and PRs leave the window until then, whatever they do, except a session waiting on your answer or an "Allow / Deny" prompt. The project shows under **Snoozed** as one line with its time: click it to list its sessions, and right-click it to wake it now. When the snooze ends, the sessions it hid come back, even old ones, and stay for your next 7 worked days unless you touch them. Project snoozes are kept in `~/Library/Application Support/blackroija/snoozed-projects.json`.

At the bottom, **PRs** lists the open PRs that your sessions work on, under the same rule as the session list. Click "PRs" to fold the list.

<img src="docs/prs.png" alt="The PR list, grouped by repo, with a colored dot and a note for each PR" width="486">

Right-click the window for Refresh and Quit.

## Requirements

- macOS 14 or later.
- Swift: install the Xcode command line tools with `xcode-select --install`.
- The Claude desktop app, with sessions in the Code tab.
- The GitHub CLI (`gh`), installed with Homebrew and logged in (`gh auth login`). It's used read-only, once a minute. Without it, the window still works but shows no PRs.
- The `claude` command, logged in. The window uses it to ask Claude Haiku whether a session's latest reply waits on you or only on something else, like CI or another PR. It asks when the desktop app hasn't saved a status for that reply, or when the session still has a background command running. It sends the last 6,000 characters of the reply through your own login, so it counts toward your Claude usage. It asks once per reply and keeps the answer in `~/Library/Application Support/blackroija/grades.json`. When a new version changes how it asks, recent replies are asked again once. When it can't ask, a line at the bottom of the window says why, for example that `claude` is signed out and the command to sign in again.

## Install

With Homebrew (it builds from source, so it needs the Xcode command line tools):

```bash
brew install hypefury/tap/blackroija
```

```bash
brew services start hypefury/tap/blackroija
```

The second command starts it now and at every login. When a new version is out, the bottom of the window shows a line with an Update button. It runs `brew upgrade` and restarts the app. This only exists in the Homebrew install.

Or from a clone:

```bash
git clone https://github.com/Hypefury/blackroija.git ~/workspace/blackroija
```

```bash
cd ~/workspace/blackroija && ./build.sh && open "blackroija.app"
```

To have it open at login:

```bash
cd ~/workspace/blackroija && ./install-login-item.sh
```

After changing the code, rebuild and restart it:

```bash
cd ~/workspace/blackroija && ./build.sh && pkill -x blackroija; sleep 1; open "blackroija.app"
```

## Which sessions and PRs it shows

The window shows sessions from every folder, grouped by the folder name of their repo, in name order. It finds the repo by its git folder, so worktrees count too.

The PR list shows the open PRs that the sessions in the list work on: sessions that are working, or were active within your last 7 working days. When a session drops out of the list, its PRs drop out with it, and a PR no session works on isn't listed. Nothing to set up. A PR opened by someone else is marked with their GitHub name.

## How it works

- Sessions: `~/Library/Application Support/Claude/claude-code-sessions/*/*/local_*.json`, one file per session. Each one holds the title, folder, PRs, last activity, whether it's archived, and the status the app saves after each turn. Archived sessions are skipped.
- Conversation logs: `~/.claude/projects/*/<session>.jsonl`. They tell whether Claude is mid-turn, whether a question card or plan is unanswered, whether background work is still running, and whether the turn ended on an error.
- The desktop app's log: `~/Library/Logs/Claude/main.log`. It tells which "Allow / Deny" prompts are still unanswered, including ones a helper agent raised.
- Everything refreshes every 5 seconds, and PRs every 60 seconds.
- The window floats above other windows, stays on the desktop you put it on, and keeps running when closed. Quit it from the right-click menu.
- Opening a session uses the `claude://claude.ai/epitaxy/<session id>` link.

These files belong to the Claude desktop app and aren't a public API, so an app update can break the window.

## The name

Named after the Kalmah song "Black Roija": [listen to it on YouTube](https://www.youtube.com/watch?v=70pW0ozwKBU).
