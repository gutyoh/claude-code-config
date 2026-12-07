# Hooks

Every hook this configuration ships: when it runs, what it does, and how to
change it. The scripts live in `.claude/hooks/` and are linked into
`~/.claude/hooks/`. Where each one is registered decides where it runs:

- **User**: `setup.sh` and `setup.ps1` add it to your user `settings.json`, so
  it runs in every project.
- **Repo**: this repository's `.claude/settings.json` registers it, so it runs
  in this checkout; `./setup.sh --overwrite-settings` makes these your user
  defaults as well.
- **Plugin** and **agent**: see the hook's section.

| Hook | Event (matcher) | Registered | What it does |
|------|-----------------|------------|--------------|
| [`enforce-git-pull-rebase.sh`](#git-pull-rebase) | `PreToolUse` (`Bash`) | Repo | Adds `--rebase` to `git pull` |
| [`open-file-in-ide.sh`](#ide-diagnostics) | `PreToolUse` (`mcp__ide__getDiagnostics`) | User | Opens the file in your IDE before diagnostics |
| [`refresh-usage-cache.sh`](#usage-cache) | `PreToolUse` (`.*`), `Stop` | Repo | Keeps the status line's usage reading fresh |
| [`guard-mcp-key.sh`](#mcp-key-guard) | `PreToolUse` (`mcp__(tavily\|brave-search)__.*`) | Repo | Blocks a search call whose API key is missing |
| [`rate-limit-brave-search.sh`](#brave-search-rate-limit) | `PreToolUse` (`mcp__brave-search__.*`) | Repo | Spaces Brave Search calls to the plan's rate |
| [`auto-rotate-mcp-key.sh`](#mcp-key-rotation) | `PostToolUse` (`mcp__(tavily\|brave-search)__.*`) | Repo | Moves to the next key when one runs out of quota |
| [`guard-public-text.sh`](#public-text-guard) | `PreToolUse` (`Bash`) | User | Blocks text bound for a public repository that your scanner flags |
| [`session-name.sh`](#session-names) | `SessionStart` (`startup`), `UserPromptSubmit` | User | Names each session once, at its first prompt |
| [`session-account.sh`](#session-accounts) | `SessionStart` (every source) | User | Records each session's account; warns when a resume changes it |
| [`session-remote-title.sh`](#remote-control-titles) | `SessionStart` (every source), `UserPromptSubmit` | User | Gives the session's Remote Control entry the session's name |
| [`stop-nudge.sh`](#stop-nudge) | `Stop` | Plugin | Nudges a routed model that announces a step and stops |
| [`sql-guardrail.sh`](#database-guardrail) | `PreToolUse` (`Bash`) | Agent | Blocks destructive database commands |

Hooks read the event as JSON on stdin and need `jq`. On Windows they run under
[Git for Windows](https://gitforwindows.org/)' bash.

## Git pull rebase

Adds `--rebase` to every `git pull` Claude runs, for a linear history:

```bash
git pull origin main            # what Claude asked for
git pull --rebase origin main   # what runs
```

## Public text guard

GitHub keeps every revision of a pull request or issue description and has no
API to delete one, so private text has to be stopped before it is published.
Before a Bash command publishes to a **public** GitHub repository, this hook
hands what it would publish to your scanner and blocks the call when the
scanner exits non-zero:

| Command | What is checked |
|---------|-----------------|
| `gh pr`/`gh issue` `create`, `edit`, `comment`, `review`, `close`, `merge`; `gh release`/`repo`/`label` `create`/`edit`; `gh gist create`/`edit`; `gh workflow run` | The command's text, and every `--body-file`/`-F` file |
| `gh api` that writes: a field, `--input`, a non-GET method, or a graphql `mutation` | The command's text, `--input` files, and `-F field=@file` files |
| `git commit` | The message, inline or from `-F`/`--file` |
| `git push` | The message of every local commit the pushed-to remote lacks, on any branch, plus annotated tag messages when tags go too |

A `gh api` read (no field, no `--input`, GET or HEAD, or a graphql query)
publishes nothing and passes unscanned, whatever its endpoint names. Each verb is
detected separately, so a read chained to a write (`gh api … && git commit -m …`)
still has the write checked. git's global options (`git -c k=v commit`) do not
hide a commit or push.

The scanner is yours, so the list of what is private never enters a public
repository. `CLAUDE_LEAK_GUARD` holds its command; the hook appends the file
paths, and `~/` at the start of a word is expanded. For example, a fleet tool
whose needles come from a private repository:

```json
{ "env": { "CLAUDE_LEAK_GUARD": "workstation --fleet ~/fleet leak-guard" } }
```

- **Opt-in:** with `CLAUDE_LEAK_GUARD` unset the hook does nothing.
- **Public only:** the repository comes from `-R`/`--repo`, a `gh api
  repos/<owner>/<name>` endpoint, the remote a `git push` names (else
  `origin`), a leading `cd <dir> &&`, or `git -C <dir>`. `gh repo view` gives
  its visibility, cached for a day. Private and internal repositories, and
  remotes outside GitHub, pass unchecked. An unknown visibility is checked as
  public, and so is a command naming two repositories, or a push to a word
  that is neither a remote nor a URL.
- **Addresses are not text:** an endpoint or `-R` value says where text goes,
  so it is left out of the scan; an owner a needle matches can be addressed.
- **Fails closed:** a scanner that cannot run, or a body file the hook cannot
  read, blocks the call. A body file named through a variable (`--body-file
  "$F"`) is refused: write the literal path.
- Local paths in the command, the files it reads and the `cd`/`-C`
  directory, are not part of what gets published and are left out of the scan.

## IDE diagnostics

Opens the file in your IDE before Claude calls `mcp__ide__getDiagnostics`.
JetBrains IDEs time out on diagnostics for a file that is not the active tab
([anthropics/claude-code#3085](https://github.com/anthropics/claude-code/issues/3085)).
Every agent that reads diagnostics benefits, `sonarqube-fixer` most.

The IDE is chosen in this order:

1. `CLAUDE_IDE`, when set: `export CLAUDE_IDE="cursor"`.
2. The IDE that is running, found with `pgrep`.
3. The first installed command, in the order `code-insiders`, `cursor`,
   `windsurf`, `code`, `pycharm`, `idea`.

Supported commands: `code`, `code-insiders`, `cursor`, `windsurf`,
`antigravity`, `pycharm`, `idea`, `webstorm`, `phpstorm`, `goland`, `rider`,
`clion`, `rubymine`.

## Usage cache

Runs on every tool call and when a turn ends. When the cached usage reading is
older than `USAGE_CACHE_TTL` (60 seconds), it makes one small background request
and writes the plan's rate-limit headers from the response to
`~/.claude/cache/claude-usage.json`. The status line falls back to that file
when Claude Code has not passed a reading yet. A fresh cache exits at once.

## MCP key guard

Blocks a Brave Search or Tavily call when its API key is not configured, and
suggests `/web-search`, which needs no key. Without it the MCP server fails
with a less useful error.

## Brave Search rate limit

Serializes Brave Search calls and keeps them apart by at least
`BRAVE_API_RATE_LIMIT_MS` (default `1100`, the free plan's one request per
second with a margin; `50` suits paid plans). Without it parallel searches get
HTTP 429.

## MCP key rotation

After a Brave Search (HTTP 429) or Tavily (HTTP 432) call reports an exhausted
quota, runs `mcp-key-rotate <service>` to move to the next key in the pool and
tells you to restart the session, since the running MCP server keeps the old
key. It waits `AUTO_ROTATE_COOLDOWN_SEC` (default 300) before rotating again.
See [How to add an MCP server](how-to-add-mcp-server.md#set-up-key-rotation-optional).

## Session names

Names each interactive session once, at its first prompt, as
`<provider>-<host>-<start>-<topic>-<id>`, for example
`claude-lap-1012T1412-btree-page-splits-0ed0b890`, and never renames it: the
name is how `--resume` and other sessions find it. A resumed session named in
the hook's earlier form gets the current one at its next prompt. Details and switches in
[Configuration: session names](configuration.md#session-names).

## Session accounts

With several accounts ([`claude-as`](how-to-use-multiple-accounts.md)), any
account can resume any session. This hook records the home
(`CLAUDE_CONFIG_DIR`) and the login (account and organization ids) each session
starts in, in `~/.local/state/claude-as/sessions`. When a session resumes under
another account, Claude Code shows:

```text
This session last ran as you@work.example and now runs as you@home.example.
To go back: /exit, then claude-as you@work.example -r <id>
```

In a home named after another account than its login (a `/login` inside it
changed the login), it says that too, and that `claude-as --tidy` renames it.

`claude-as -r <id>` and `claude --resume <id>` read the record, together with the
owner in the transcript, to pick the account, also when herdr resumes its panes
after a restart ([order](how-to-use-multiple-accounts.md#resume-a-session-as-its-account)).
claude-as adds its own "chosen" lines there; the notice compares starts only.
Bad input never blocks a session, and the record keeps its newest 4000 lines
past 1 MB.

## Remote Control titles

With Remote Control on at startup (`remoteControlAtStartup`), resuming a session,
above all as another account, can register a new remote session under an
auto-generated name such as `myhost-graceful-unicorn` or a title Claude writes
from the next prompt. `--name` and `/rename` do not reach that entry. This hook
watches the session in the background, for 90 seconds after each start and
prompt, and gives its entry in claude.ai/code and the Claude app the session's
own name as soon as the remote id is there, and again if the name changes in
that time, as when [session-name.sh](#session-names) renames at the same prompt:

- **Which names**: only a name someone chose (`/rename`, `--name`, a hook such as
  [session-name.sh](#session-names), or another session). A name Remote Control
  made up is never sent, and one chosen during the watch replaces it.
- **How often**: once per remote session and name, recorded in
  `${XDG_STATE_HOME:-~/.local/state}/claude-code/remote-titles`, with one
  watch per session at a time. A refusal is not repeated. A server error, a
  rate limit, or a login Claude Code has not renewed yet is tried again after 4,
  then 8 seconds. After the third failure the watch ends, so the next event tries again. A registry file left by a
  crashed process is passed over: the entry of the running process wins, else
  the newest.
- **Login**: the session's own (the home's macOS Keychain entry, else
  `<config>/.credentials.json`). The hook never refreshes it, so with an expired
  token it does nothing, and the token reaches curl on stdin, not in the process
  list.
- **Endpoint**: `PUT /v1/code/sessions/<id>`, the one the claude.ai rename uses.
  It is not documented; if it changes, nothing happens and Remote Control keeps
  its own title.
- **Proxy**: `CLAUDE_REMOTE_TITLE_HTTPS_PROXY`, else `STATUSLINE_HTTPS_PROXY`,
  when set; empty means direct. A router that intercepts the session's traffic
  (its CA trusted by Node only) would otherwise fail the request's TLS.
- **Skipped**: a `claude -p` or SDK run, and a session whose `ANTHROPIC_BASE_URL`
  points elsewhere, since neither has a Remote Control entry.
- **Opt out**: `CLAUDE_REMOTE_TITLE=off`. `CLAUDE_REMOTE_TITLE_WAIT` (default 90)
  is how long it waits for the remote id; `CLAUDE_REMOTE_TITLE_FOREGROUND=1` runs
  it in the foreground, to debug it.

## Stop nudge

Some models routed into Claude Code end a turn by announcing a step ("writing
the summary now") without calling a tool. For models matching
`STOP_NUDGE_MODELS` (default `muse-*`), this hook sends one nudge to take that
step, at most `STOP_NUDGE_MAX` (default 6) per session. Claude models are never
nudged. `STOP_NUDGE=off` disables it.

It ships as a plugin, `.claude/skills/config-hooks`, which Claude Code loads in
place from `~/.claude/skills/`; see
[Configuration: plugin hooks](configuration.md#plugin-hooks).

## Database guardrail

One hook for every database CLI, registered in the frontmatter of the
`databricks-expert`, `sql-expert` and `mongodb-expert` agents rather than in
`settings.json`, so it applies only while they run.

| Level | CLIs | Blocks | Allows |
|-------|------|--------|--------|
| **STRICT** | `databricks` | Every mutation: `INSERT`, `UPDATE`, `DELETE`, `TRUNCATE`, `MERGE`, `DROP`, `CREATE`, `ALTER`, `GRANT`, `REVOKE` | `SELECT`, `DESCRIBE`, `SHOW`, `EXPLAIN` |
| **STANDARD** | `psql`, `mysql`, `sqlcmd`, `sqlite3`, `duckdb`, `sqlplus`, `clickhouse-client` | `DROP DATABASE`, `TRUNCATE TABLE`, `DELETE` without `WHERE` | `INSERT`, `UPDATE`, `CREATE`, `DELETE` with `WHERE` |
| **MONGO** | `mongosh` | `db.dropDatabase()`, `collection.drop()`, `deleteMany({})` and `remove({})` with an empty filter | CRUD with filters, aggregation, indexes |

Matching is case-insensitive. A blocked command exits `2` and Claude sees why.
The hook fails open on empty input, a missing `jq` or invalid JSON, and never
blocks a command that is not a database CLI.

## See also

- [Configuration](configuration.md): the `settings.json` entries and every environment variable
- [Architecture](architecture.md#the-hook-system): how hooks fit with the rest of the setup
- [How to add an agent](how-to-add-agent.md#4-add-agent-scoped-hooks-optional): hooks that run only for one agent
