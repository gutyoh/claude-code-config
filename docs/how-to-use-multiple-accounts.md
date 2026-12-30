# How to Use Multiple Claude Accounts

Keep several Claude accounts signed in at once (for example, a work Team seat
and a personal Pro or Max plan) and pick one by email when you start Claude
Code. A session started as one account can be continued as another.

## How it works

Claude Code keeps one login per configuration directory, and its
[authentication docs](https://code.claude.com/docs/en/authentication#log-in-with-multiple-accounts)
recommend one directory per account through `CLAUDE_CONFIG_DIR`. `claude-as`
builds on that:

- `~/.claude` stays the main home. Each extra account gets `~/.claude-<email>`.
- An extra home links back to `~/.claude` for what every account shares:
  settings, hooks, skills, agents, rules, plugins, statusline, plans, file
  history and the session history in `projects/`. That is why `--resume`
  and `--continue` find any session, whichever account started it.
- It keeps its own login, `.claude.json`, prompt history (`history.jsonl`; Claude Code refuses a linked one), the organization's
  managed settings, caches, and anything a later Claude Code release adds.
- Accounts are found, not configured: `claude-as` reads the email, plan and
  organization each home signed in with. Folder names do not matter.

## Add an account

```bash
claude-as --add you@example.com
```

This opens Claude Code's own sign-in for that email. On a machine without a
browser, open the printed link elsewhere and paste the code back. Arguments
after the email go to `claude auth login`, for example `--sso` for an
Enterprise login.

The sign-in happens in a staging folder. The home gets its name,
`~/.claude-you@example.com`, only once the login is known to be that email. If
the browser signs in another account, or the sign-in is left unfinished,
nothing is kept: sign out of the other account in the browser, or use a
private window, and run it again. A second organization of the same email gets
`~/.claude-you@example.com-<organization>`. No home is ever named `-2` or `-3`.

Each account signs in once per machine. Never copy a credentials file between
machines: Claude Code rotates the token, so both copies stop working.

## Use an account

```bash
claude-as                              # at a terminal: pick the account, then start it
claude-as --pick --continue            # pick, then pass claude's arguments on
claude-as --list                       # list accounts: email, plan, organization, home
claude-as you@example.com              # start Claude Code as that account
claude-as you@example.com --continue   # claude's own arguments follow the email
claude-as you@example.com --yolo       # the same; bypass permissions is the default
claude-as you@example.com --permission-mode plan   # a mode you name wins
CLAUDE_AS=you@example.com claude-as -p "hi"   # a default, per shell or per folder
```

An account starts as plain `claude` does with the shell function `setup.sh`
installs: in bypass permissions (`--dangerously-skip-permissions`), unless the
arguments choose a `--permission-mode`, which then wins while bypass stays one
of the modes `Shift+Tab` cycles through. `--yolo`, `-a`, `--unsafe`, `--bypass`
or `-adskp` right after the email is accepted and changes nothing.

An account is named by its whole email, in any case. Part of an email runs
nothing and lists the emails it is part of: a part that names one account today
would name another once a similar one is added, and a script would then run
the wrong account or none, so only whole names are accepted.

When one email belongs to two organizations, such as a personal plan and a team,
add one of them whole: the plan (`claude-as you@example.com/team`, or
`/team/max_5x`), the organization's name, or its id, which never changes.
Ambiguous names list every match and run nothing. `--add` prints the shortest
name that is whole. A home's path names it directly: `claude-as ~/.claude-work`.
One account signed in to two homes runs from `~/.claude`, or else the first.

Plain `claude` keeps using `~/.claude`, so it runs as whatever account
`~/.claude` itself signed in with; `--check` names it. To be asked every time,
start Claude Code with `claude-as` instead, or alias `claude` to it in your
shell.

### Pick an account

At a terminal, `claude-as` with no arguments shows every signed-in account
once, by the name it takes on the command line, with its plan and
organization, and starts the one you pick. It uses
[gum](https://github.com/charmbracelet/gum) when installed, else
[fzf](https://github.com/junegunn/fzf), else a numbered menu that needs
nothing; `CLAUDE_AS_PICKER=gum|fzf|menu` chooses. Cancelling starts nothing.

Without a terminal (a script, a pipe, a launchd job) it never asks: it lists
the accounts as before, and `--pick` refuses with status 2 rather than wait.
With `CLAUDE_AS` set it runs that account without asking.

## Resume a session as its account

A session belongs to the login that started it: Claude Code (2.1.333 and
later) writes that login's account and organization ids into the transcript,
and stops a session continued as any other login until someone answers.
`claude-as` resumes a session as the account it belongs to, or as the one you
last moved it to by name (next section), so nothing stops:

```bash
claude-as -r <session id>          # as its account
claude-as -c                       # this folder's newest session, the same way
claude --resume <session id>       # the same, through the claude shell function
```

A session name made by [`session-name.sh`](hooks.md#session-names) works in
place of the id. herdr resumes its panes after a restart with
`claude --resume <id>`, so they come back as their own accounts too. A
session resumes as the first of:

1. the account you last moved it to (next section), unless it has started as
   another login since;
2. the login that owns it, from its transcript;
3. the login of its newest start in the record
   ([`session-account.sh`](hooks.md#session-accounts)), or that start's home
   for a record from before the ids;
4. the account whose prompt history holds it last.

Accounts are told apart by their ids, never by a home's name: a `/login` inside
a home changes its account and keeps its name, and `claude-as --check`, every
launch in it and every session start there say so until `claude-as --tidy`
renames it. The `claude` functions for bash, zsh, POSIX shells, fish and
PowerShell all do this; PowerShell's reads the record without `claude-as`, so it
follows the home of the record's newest line, by path, and does not carry a
moved session past Claude Code's question (it drops an inherited switch, as the
others do). `--continue` takes the folder's newest session, as Claude Code does.
Set `CLAUDE_CONFIG_DIR` to choose the home yourself. When `claude-as --where`
fails, the function says so and runs as `~/.claude`.

A `claude.fish` you wrote yourself is left alone by `setup.sh`, which then
prints the lines that route a resume. Add them at the top of the function,
outside any `if` or `switch`, and start Claude Code with `command $dialog
claude ...`, so the account question is decided for each session and never
inherited from the one that opened the shell:

```fish
set -l home (__claude_as_home $argv)
test -n "$home"; and set -lx CLAUDE_CONFIG_DIR $home
set -l dialog env -u CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG
command -q claude-as; and command claude-as --moved $argv >/dev/null 2>&1
and set dialog env CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1
```

`setup.sh` installs `__claude_as_home` beside it, in
`$XDG_CONFIG_HOME/fish/functions/`.

Remote Control's list belongs to each account, so a session resumed as
another account is registered there anew. The resume passes the session's
own name with `--remote-control`, which keeps the phone showing the name the
session has everywhere else ([Session names](configuration.md#session-names)).

## Continue a session as another account

When one account reaches its usage limit:

```bash
/exit
claude-as other@example.com --continue
claude-as other@example.com -r <session id>
```

Naming another account than the one a session runs as asks first, on a
terminal:

```text
claude-as: session <id> runs as you@work.example
Continue it as other@example.com? [y/N]
```

Once you agree (or `--move` does, below), `claude-as` records the choice: the
session keeps running as that account on later resumes, through `claude-as -r`,
`claude --resume` and herdr's restarts alike, until it starts as another login.
Those launches set `CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG=1` (Claude Code 2.1.337
and later; `claude-as --check` flags older ones), so Claude Code does not ask
again about the move you answered, and `claude-as -r` says the session stays
where you moved it. Every launch decides that switch again: one inherited from a
moved session's shell is dropped, and so is one exported in a shell profile. To
turn Claude Code's question off everywhere, set it in `~/.claude/settings.json`
instead: `"env": {"CLAUDE_CODE_DISABLE_ACCOUNT_DIALOG": "1"}`. Without a
terminal to ask at, a move by name runs once and records nothing, and a
`--fork-session` leaves the original where it was. A plain `claude --resume` in
another account's home, or a `/login` inside a running session, still meets
Claude Code's question: its "Copy to …" answer starts a new session under a new
id, which nothing here tracks, so prefer "Exit" and `claude-as -r <id>`.

Two emails that start alike are easy to mix up, and a shell's suggestion from
history fills in the last one typed. Resumed inside Claude Code with `/resume`,
the session shows the same warning once it starts.

Accounts on Free, Pro and Max plans fall under Anthropic's consumer terms; Team
and Enterprise fall under the commercial terms. Continuing a work session as a
personal account sends that work to the personal account. Check its
[privacy settings](https://claude.ai/settings/data-privacy-controls) first.

Do not open the same session in two accounts at the same time: both would write
to one transcript.

## Move every session in herdr to one account

When sessions run in [herdr](https://herdr.dev) panes, `--move` does the
`/exit` and resume above in each pane on this machine:

```bash
claude-as --move other@example.com --dry-run   # what would move, and what it would end
claude-as --move other@example.com             # move them
claude-as --move other@example.com --pane w1:p3 --force
```

- Each session resumes in its own pane, from the folder it was launched in,
  under its own Remote Control name, and in the permission mode it is in now
  (`Shift+Tab` changes it after launch), with the `--model`, `--fallback-model`
  and `--add-dir` it was started with. `--settings` and `--mcp-config` stay
  behind: a wrapper that adds them per account adds the new account's again.
  One already on that account stays.
- The session is the one Claude Code itself records for the pane's process.
  When herdr names another, as after a `claude -p` run from that pane, when
  there is no such record, or when the session has no transcript to resume,
  it is left alone.
- It waits for an agent to go idle, at most `--wait` seconds (default 600), and
  leaves a busy one alone.
- A session whose Bash tool still runs background jobs, such as a dev server,
  is left alone and its jobs listed: they end when the session exits. Stop
  them, or move it anyway with `--pane <id> --force`. So is one whose claude
  process herdr cannot show, since its jobs cannot be checked.
- The pane is resumed by this `claude-as` itself, by its full path, so an older
  copy on `PATH` never answers. Each run writes a session's resume command to
  `~/.local/state/claude-as/move-<time>-<pid>.resume` before `/exit` and
  drops it once the session runs again. A session the run leaves exited is
  listed at the end with its command: run that in its pane.
- Run from inside a herdr pane, the whole run goes on in the background and
  that pane's session moves last, once its agent finishes the turn. It prints
  where its log is and the `kill` that stops it.
- `Ctrl+C`, or `kill` for a background run, stops after the session in
  flight: a session already sent `/exit` is resumed first.
- The question above is answered for each session `--move` restarts, and for
  no other.

On another machine, run it there: `ssh <host> claude-as --move other@example.com`.

## Check every account

```bash
claude-as --check            # signed in, named after its login, links in place, sees the shared history
claude-as --relink           # link what a home is missing, record Code Mode's answer where it is on
claude-as --tidy --dry-run   # what --tidy would do
claude-as --tidy             # one home per account, each named after it
```

`--tidy` repairs homes that older versions of `claude-as` left behind:

- A home that is not signed in, or that holds the same account and
  organization as an earlier one, is archived to
  `~/.local/state/claude-as/removed/`. Its prompt history is kept, and its
  credentials are deleted (not revoked, so the home that stays remains signed
  in). Sessions recorded there resume in the home that stays.
- A home whose name holds another email, or a retry number such as `-3`, is
  renamed after its login, along with its Keychain entry on macOS. The entry
  is copied, read back, and the old one deleted only once the renamed home is
  signed in; any failure leaves the old home and its entry as they were.
  `security -i` reads one command per 4096-byte line
  ([anthropics/claude-code#28901](https://github.com/anthropics/claude-code/issues/28901)),
  so a login too long for one line, which would be stored cut, keeps its home
  where it is. Over SSH or from an agent session the Keychain shows the entry
  but refuses its secret, so such a home also stays; run `--tidy` from a
  terminal of the desktop session. There, macOS may ask to allow `security`
  access to the entry, and `--tidy` waits until you answer.
- A name without an email, such as `~/.claude-work`, is your own choice and
  stays.
- A home a running session uses is never archived. It is renamed only when its
  login is the home's `.credentials.json` (Linux, or macOS over SSH): the
  session goes on through a link at the old path, and a later `--tidy` drops
  the link once the session ends. A Keychain login cannot be shared that way,
  so that home is left alone until its sessions end. `claude-as --move` ends
  and resumes them for you.

`--check` makes no model request. It writes a small canary session to the
shared history and asks each home to find it, so a Claude Code release that
stops reading linked history shows up as a failure. The probes run outside the
herdr pane `--check` runs in, so the pane keeps its own session.

### Plain `claude` runs the wrong account

A `CLAUDE_CONFIG_DIR` kept where every shell reads it (`set -Ux` in fish,
`launchctl setenv` on macOS) sends every plain `claude` to that home, whatever
account it holds. Claude Code gives the variable priority, so the `claude`
functions for bash, zsh, POSIX shells and fish still run there, and warn first
when the home is misnamed or lacks the shared settings. `claude-as --check` finds
the variable and prints the command that removes it:

```bash
claude-as --check                # FAIL  fish sets CLAUDE_CONFIG_DIR=... in every shell
set -eU CLAUDE_CONFIG_DIR        # in fish
```

Then restart what was already running, herdr included: a program keeps the
environment it started with. To choose a home for one command, set the variable
for that command alone, or name the account: `claude-as you@example.com`.

A home that ran that way may hold a `settings.json` or `projects/` of its own,
which `--relink` never replaces. Once no session uses the home, move them out of
it, run `--relink`, and keep what you moved until you have what you need from it.

`setup.sh` and `setup.ps1` refuse to install into an account home: its links
would become copies, and the shared settings would run that home's hooks.

## Notes

- Remote Control, claude.ai connectors and usage limits belong to each account.
  On your phone, switch the Claude app to the account whose sessions you want.
- [Code Mode](https://code.claude.com/docs/en/code-mode) asks each account once
  before its first session. Where it is on (`setup.sh --code-mode`), a start,
  `--add` and `--relink` record that answer, so a session started unattended
  does not stop at it. A session started in Code Mode resumes in it, even once
  Code Mode is off for new sessions, and without Remote Control, which does
  not run in Code Mode. Where `remoteControlAtStartup` is on but Code Mode is
  on too, `--check` notes it: those sessions never appear in other machines'
  `ListAgents`, so `SendMessage` cannot reach them.
- `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`,
  `ANTHROPIC_PROFILE` and the cloud provider switches outrank every login.
  `claude-as` warns when one is set.
- On a machine whose managed settings set `forceLoginOrgUUID`, homes of other
  organizations refuse to start. `--check` notes such a policy.
- On macOS the login is in the Keychain, one entry per home. The statusline
  reads the entry of the home in use.
- Settings are shared, so changing the model in one account changes it in all.
