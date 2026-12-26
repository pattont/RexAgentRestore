<h1 align="center">Rex Agent Restore</h1>

<p align="center"><b>Restart Rex and your agent chats come back.</b></p>

<p align="center">
  <a href="https://github.com/pattont/RexAgentRestore/actions/workflows/test.yml"><img src="https://github.com/pattont/RexAgentRestore/actions/workflows/test.yml/badge.svg" alt="test"></a>
</p>

> [!IMPORTANT]
> ## Check which program will restore each chat
>
> Run `rex-agent-restore audit` to see the decision for each terminal pane.
> Rex Agent Restore defers to a matching, chosen and trusted
> [Program Resume](https://www.superlogical.com/rex/docs/features/session-restore)
> record. If Rex rejects the report or the agent never sends one, the
> shell integration can restore the saved chat.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/hero-dark.svg">
    <img src=".github/assets/hero-light.svg" width="100%" alt="A Rex window after a restart. Claude Code, Codex and OpenCode have each resumed their chat in their own pane: Codex and OpenCode under a line reading 'rex-agent-restore: resuming … chat', and Claude Code resumed by Rex's own Program Resume.">
  </picture>
</p>

[Rex](https://www.superlogical.com/rex) restores your sessions, tabs, panes
and their folders after its server restarts. Whether Rex can also restart
a program depends on what it reports and the rules on that particular server.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/restart-dark.svg">
    <img src=".github/assets/restart-light.svg" width="100%" alt="Two Rex windows after a Rex restart. Rex resumes Claude Code itself (Program Resume). Without Rex Agent Restore, the Gemini CLI, Codex and OpenCode panes are empty shell prompts. With it, they are back in the chats they were running.">
  </picture>
</p>

Rex Agent Restore brings back chats in their original panes and folders
for 17 coding agents. It uses shell and agent hooks without a background service.

> Rex Agent Restore is an independent, community project. It is not made by,
> affiliated with, or endorsed by Superlogical (the makers of Rex) or herdr.

## Install

```sh
brew tap pattont/rex-agent-restore https://github.com/pattont/RexAgentRestore
brew trust --formula pattont/rex-agent-restore/rex-agent-restore
brew install rex-agent-restore
rex-agent-restore install
```

Then open a new terminal tab.

- `brew trust` is how Homebrew 7 lets you install from a tap outside Homebrew.
- `rex-agent-restore install` finds the agents you have and sets each one up
  (see [What it touches](#what-it-touches)).
- **Using Codex?** Codex runs a new hook only after you approve it. Run `/hooks`
  in Codex once and approve "Rex Agent Restore".

### Before your first restart

Agents save their chat when it starts, so chats that were already open when
you installed haven't been saved. `capture` finds the agents running in your
Rex panes and looks up each one's chat ID from the agent's own session files,
so those chats come back too:

```sh
rex-agent-restore capture
```

### Coming from herdr

Move your herdr workspaces into Rex once, then turn herdr off. Each workspace
becomes a Rex session with the same tabs, splits and folders, and every agent
pane resumes its chat:

```sh
rex-agent-restore import-herdr --dry-run   # see what it would create
herdr server stop                          # so no chat runs in two places
rex-agent-restore import-herdr
```

From then on, Rex keeps your chats across restarts by itself, so herdr doesn't
need to run. The import also saves each chat, so the next Rex restart brings
it back. Running it again skips workspaces it has already imported.

## Supported agents

The table shows the fallback commands. The same agent can use native
resume in one pane and require the fallback in another.

| Agent | Tested | How it hooks in | Resumes with |
| --- | --- | --- | --- |
| Claude Code | ✅ real test | `SessionStart` hook | `claude --resume <id>` |
| OpenCode 2.x | ✅ real test | TUI plugin | `opencode --session <id>` |
| Codex | 🧪 beta | `SessionStart` hook (approve once in `/hooks`) | `codex resume <id>` |
| Grok Build | 🧪 beta | `SessionStart` hook | `grok --resume <id>` |
| Gemini CLI | 🧪 beta | `SessionStart` hook | `gemini --resume <id>` |
| GitHub Copilot CLI | 🧪 beta | `SessionStart` hook | `copilot --resume=<id>` |
| Cursor Agent | 🧪 beta | `sessionStart` hook | `cursor-agent --resume <id>` |
| Factory Droid | 🧪 beta | `SessionStart` hook | `droid --resume <id>` |
| Antigravity CLI | 🧪 beta | `SessionStart` and `PreInvocation` hooks | `agy --conversation <id>` |
| Devin CLI | 🧪 beta | `SessionStart` hook | `devin --resume <id>` |
| Kimi Code | 🧪 beta | `SessionStart` hook | `kimi --session <id>` |
| Qoder CLI | 🧪 beta | `SessionStart` hook | `qoder --resume <id>` |
| Qwen Code | 🧪 beta | `SessionStart` hook | `qwen --resume <id>` |
| Letta Code | 🧪 beta | `SessionStart` hook | `letta --conversation <id>` |
| pi | 🧪 beta | extension | `pi --session <file>` |
| oh-my-pi | 🧪 beta | extension | `omp --resume=<file>` |
| Kilo Code CLI | 🧪 beta | plugin | `kilo --session <id>` |

- **✅ real test:** run with the real agent through a full save, Rex restart, and
  resume.
- **🧪 beta:** built from the agent's own documentation and source. Automated
  tests cover its hook file format and event fields, but it hasn't been run
  end to end with the real agent yet.

If an agent doesn't come back for you, please
[open an issue](https://github.com/pattont/RexAgentRestore/issues) with the
output of `REX_AGENT_RESTORE_DEBUG=1`. Reports that a beta agent works are
welcome too.

### How to check for native support

Run `rex-agent-restore audit` after updating Rex or any agent. Use
`rex-agent-restore audit --json` for scripts. Both read the live Rex server
and local metadata. They never type commands, start agents or change records.
The output omits command arguments, environment values, chat IDs and paths.

| Owner | Meaning |
| --- | --- |
| `rex` | Rex chose and trusted a resume command. |
| `restore` | The shell integration has a saved fallback. The configured mode controls whether it launches automatically. |
| `override` | A manual setting delegates to Rex without a live report. |
| `mismatch` | The saved fallback points to a different agent or chat. Check it before restarting Rex. |
| `uncovered` | An agent is visible but has neither a trusted report nor an active fallback. |
| `none` | No agent or saved chat was identified. |

`SAVED` indicates an active pane record. `BACKUP` indicates a recent recovery
copy. A hook may run before the agent reports to Rex, so a saved record can
coexist with a native report. The shell checks again before launching.
`audit --json` reports `matches` when it can compare the saved ID with a
standard Codex or Claude resume UUID. A null value means the comparison
was unavailable. An agent mismatch also returns false.
`unavailable` means the server could not provide the report. An empty
report list appears as `none`. Neither is proof that an agent lacks support.

Codex can compact an attached chat in the same process as its parent.
When `sqlite3` and Codex's parent metadata are available, the hook ignores
these child events so the pane keeps its parent chat. Explicit resumes
can still select the attached chat.

For example, [Codex 0.176.0](https://github.com/openai/codex/releases/tag/rust-v0.176.0)
added terminal resume. On Rex Server 1.0.1 for macOS, a report using the
absolute path to Codex can get `no_rule` even though `rex config check`
shows a rule for `codex resume <uuid>`. The fallback stays active in that case.
[Pi](https://github.com/earendil-works/pi/releases/tag/v1.7.0),
[Copilot CLI](https://github.com/github/copilot-cli/releases/tag/v1.0.119)
and [OpenCode's Rust client](https://github.com/anomalyco/opencode/pull/68784)
also support reporting. Check each live pane for the decision.

**Not supported yet:**
- **Hermes Agent:** runs every chat in one shared background process, so a chat
  can't be tied to its pane.
- **MastraCode:** its hooks don't reliably report the chat ID.

## How it compares

Two other community projects connect herdr and Rex. Each takes a different
approach, and each suits a different setup:

- [**Herdrex**](https://github.com/elonnzhang/Herdrex) runs a bridge that
  serves a running herdr as a Rex host. Rex becomes a window onto herdr: your
  panes and agents live in herdr, and herdr restores them.
- [**herdr2rex**](https://github.com/tornikegomareli/herdr2rex) copies
  workspaces **between** herdr and Rex, in either direction.
- **Rex Agent Restore** makes **Rex itself** bring your chats back, so after
  moving over you don't need herdr at all.

| | Herdrex | herdr2rex | Rex Agent Restore |
| --- | --- | --- | --- |
| Where your panes live | In herdr (shown in Rex) | In Rex, after you import | In Rex |
| Agent chats after a restart | ✅ herdr restores them | ❌ Chats you start in Rex open as plain shells (`--reverse` can carry Claude Code chats back into herdr) | ✅ Rex panes resume them |
| herdr must keep running | Yes, plus the bridge | No, but then nothing keeps your Rex chats | No: import once, then turn herdr off |
| Background process | Yes (the bridge) | No | No |
| Rex features | Some don't apply to herdr panes (floating layers, Lua scripts, client actions) | All | All |
| Going back to herdr | Nothing to go back from | ✅ `--reverse` | ❌ Not a goal |

**Which one to use:**
- Herdrex, if you want to keep herdr as your engine and use Rex as the
  window.
- herdr2rex, if you want to keep using herdr and Rex side by side.
- Rex Agent Restore, if you're moving to Rex for good.

### rexurrect

[**rexurrect**](https://github.com/cemcatik/rexurrect) is like tmux-resurrect
for Rex. It saves snapshots of your sessions and rebuilds them after Rex
restarts, with each pane's earlier output (scrollback) and last command. It
resumes Claude Code and Codex chats too. Rex Agent Restore does one thing:
it leaves the restore to Rex and brings back the agent chats in the panes Rex
restored.

| | rexurrect | Rex Agent Restore |
| --- | --- | --- |
| Agents it resumes | Claude Code and Codex (others if you write the definition) | 17 fallback integrations |
| Scrollback and last command | ✅ | ❌ |
| After a restart | Closes the sessions Rex restored and rebuilds them from its snapshot, with new pane IDs | Keeps the sessions and pane IDs Rex restored |
| Background process | Yes: a save every 15 minutes | No |
| Resuming | Types the resume command for you to run (running it is opt-in) | Runs it (`REX_AGENT_RESTORE_MODE=prompt` types it instead) |
| Setup | Prints the hooks for you to add | `install` adds them, with backups and `--dry-run` |

**Use one or the other, not both.** rexurrect closes the panes Rex restored
and makes new ones. Rex Agent Restore saves each chat under its pane's ID, so
it can't find the chats in the new panes, and chats may open in plain shells.

## How it works

```text
 agent starts a chat ──► hook saves { pane ID → agent, chat ID, folder }
 you quit the agent  ──► the pane record moves to recent backups
 a launch fails      ──► the pane record stays active for another try
 Rex restarts        ──► shell is killed mid-chat, the saved chat is kept
 Rex restores pane   ──► same pane ID, new shell finds the saved chat and
                          runs the agent's resume command in that folder
```

1. **Save.** When an agent starts or switches chats, its hook (or plugin) runs
   `rex-agent-restore hook`. That saves the chat ID and folder under the Rex
   pane's ID (`$REX_BLOCK`), in `~/.local/state/rex-agent-restore/`.
2. **Handle exits.** A clean exit (status 0) or Ctrl+C (130) archives the
   pane record. Other exit codes keep it active, including startup errors,
   hangups and interruptions during a restart. Running another shell command
   after a failed launch leaves the record intact.
3. **Resume.** Rex keeps a pane's ID across restarts. When a restored pane's
   shell shows its first prompt and finds a saved chat, it runs the agent's
   resume command in the chat's folder and adds it to your shell history.
   (fish has Rex type the command into the pane instead, so it runs like a
   command you typed.)

**Native handoff.** The hook keeps a seven-day recovery copy when Rex
chooses and trusts the agent's report. At startup, the integration also
checks for a queued Rex job before the agent has a chance to report again.
This check uses the shell variables `rex_argv` and `rex_fallback_job`
observed on Rex 1.0.1 with zsh. These details may change between releases.
If a native launch fails, use the [recovery commands](#recover-chats-after-a-failed-restart).
Rex Agent Restore never adds a trust rule.

The hook works out which agent is really running from the process tree. So:
- Subagents never replace a pane's saved chat.
- Agents started from inside another agent never do either, such as a
  `claude -p` run by a tool.
- Agents that also run Claude Code's hooks (Grok, Cursor and others) are saved
  under their own name.

## What it touches

`rex-agent-restore install` only sets up agents you have installed. Before it
changes a file, it saves a copy next to it as `<file>.bak-rex-agent-restore`.
It adds its entries after your existing ones and changes nothing else in the
file. Running it again changes nothing.

- **It never approves a hook for you.** Agents that ask you to trust or approve
  hooks, such as Codex, Gemini and Grok, still ask.
- **It makes no network calls.** Saved chats are small JSON files in
  `~/.local/state/rex-agent-restore/`, readable only by you.
- **Preview and undo:** `rex-agent-restore install --dry-run` lists every change
  first, and `rex-agent-restore uninstall` removes every entry below.

Every hook runs the same command, `'/opt/homebrew/bin/rex-agent-restore' hook <agent>`.
That command reads the agent's event, saves the chat ID and folder for the Rex
pane, prints nothing, and always exits successfully, so it can't block or break
the agent. Outside Rex it does nothing.

<details>
<summary><b>Exact entries, file by file</b></summary>

**Claude Code**: `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR`). The hook
keeps a recovery copy when Rex handles the launch. Adds to `hooks.SessionStart`:
```json
{ "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook claude", "timeout": 10 } ] }
```

**Codex**: `~/.codex/hooks.json` (or `$CODEX_HOME`). Adds to `hooks.SessionStart`:
```json
{ "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook codex", "timeout": 10,
               "statusMessage": "Rex Agent Restore: save this chat for Rex restarts" } ] }
```
Codex shows `statusMessage` as the hook's name in `/hooks`.
In `~/.codex/config.toml`, it sets `hooks = true` under `[features]` if hooks
aren't on yet, because Codex ignores `hooks.json` without it. If you've set it
to `false`, it leaves it alone and tells you. It never writes `[hooks.state]`:
you approve the hook in Codex with `/hooks`.

**Grok Build**: a new file, `~/.grok/hooks/rex-agent-restore.json`:
```json
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook grok", "timeout": 10 } ] } ] } }
```

**Gemini CLI**: `~/.gemini/settings.json`. Adds to `hooks.SessionStart`:
```json
{ "matcher": "*", "hooks": [ { "name": "rex-agent-restore", "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook gemini", "timeout": 5000 } ] }
```

**GitHub Copilot CLI**: a new file, `~/.copilot/hooks/rex-agent-restore.json` (or `$COPILOT_HOME`):
```json
{ "version": 1, "hooks": { "SessionStart": [ { "type": "command", "bash": "'/opt/homebrew/bin/rex-agent-restore' hook copilot", "timeoutSec": 10 } ] } }
```

**Cursor Agent**: `~/.cursor/hooks.json`. Adds to `hooks.sessionStart`:
```json
{ "command": "'/opt/homebrew/bin/rex-agent-restore' hook cursor" }
```
The Cursor app reads this file too. The hook ignores it there and only saves
chats from `cursor-agent`.

**Factory Droid**: `~/.factory/hooks.json` if you have one, otherwise
`~/.factory/settings.json` under `hooks`. Adds to `SessionStart`:
```json
{ "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook droid", "timeout": 10 } ] }
```

**Antigravity CLI**: `~/.gemini/config/hooks.json`. Adds one named entry, `rex-agent-restore`:
```json
{ "rex-agent-restore": {
    "SessionStart":  [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook antigravity", "timeout": 10 } ],
    "PreInvocation": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook antigravity", "timeout": 10 } ] } }
```
`PreInvocation` catches the new conversation ID after `/fork`. This hook
prints `{}`, because Antigravity requires a JSON reply.

**Devin CLI**: `~/.config/devin/config.json`. Adds to `hooks.SessionStart`:
```json
{ "matcher": "", "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook devin", "timeout": 10 } ] }
```

**Kimi Code**: `~/.kimi-code/config.toml` (or `$KIMI_CODE_HOME`). Appends a marked block:
```toml
# >>> rex-agent-restore >>>
[[hooks]]
event = "SessionStart"
command = "'/opt/homebrew/bin/rex-agent-restore' hook kimi"
timeout = 10
# <<< rex-agent-restore <<<
```

**Qoder CLI**: `~/.qoder/settings.json`. Adds to `hooks.SessionStart`:
```json
{ "matcher": "*", "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook qoder", "timeout": 10 } ] }
```

**Qwen Code**: `~/.qwen/settings.json`. Adds to `hooks.SessionStart`:
```json
{ "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook qwen", "timeout": 10 } ] }
```

**Letta Code**: `~/.letta/settings.json`. Adds to `hooks.SessionStart`:
```json
{ "hooks": [ { "type": "command", "command": "'/opt/homebrew/bin/rex-agent-restore' hook letta", "timeout": 10000, "quiet": true } ] }
```

**OpenCode 2.x**: a new plugin, `~/.config/opencode/plugins/rex-agent-restore/tui.js`.
It runs in the pane's OpenCode window and, when you open or switch chats, runs
`rex-agent-restore hook opencode` with the chat ID.

**pi**: a new extension, `~/.pi/agent/extensions/rex-agent-restore.ts`. On
`session_start` it runs `rex-agent-restore hook pi` with the session file.

**oh-my-pi**: a new extension, `~/.omp/agent/extensions/rex-agent-restore-omp.ts`.
On `session_start`, `session_switch` and `session_branch` it runs
`rex-agent-restore hook omp`. It skips subagents.

**Kilo Code CLI**: a new plugin, `~/.config/kilo/plugin/rex-agent-restore.js`.
It runs `rex-agent-restore hook kilo` when a chat is created or you send a
message.

The plugins do nothing outside Rex, never write to the agent's screen, and
catch every error. Their source is in
[`share/rex-agent-restore/plugins/`](share/rex-agent-restore/plugins/).

**Your shell**: `~/.zshrc` if your login shell is zsh, `~/.bashrc` if it's
bash, a new `~/.config/fish/conf.d/rex-agent-restore.fish` if it's fish (3.5
or later). Other shells are skipped, and the installer says so; pass
`--shell zsh`, `--shell bash` or `--shell fish` to choose. For zsh and bash it
appends:
```sh
# >>> rex-agent-restore >>>
[[ -r '/opt/homebrew/share/rex-agent-restore/rex-agent-restore.zsh' ]] && source '/opt/homebrew/share/rex-agent-restore/rex-agent-restore.zsh'
# <<< rex-agent-restore <<<
```
[That file](share/rex-agent-restore/rex-agent-restore.zsh) does nothing
outside Rex. Inside Rex it adds one prompt hook. The hook archives a pane's
saved chat when you quit the agent, and resumes the chat on the first prompt
after Rex restores the pane.

The fish file sources
[`rex-agent-restore.fish`](share/rex-agent-restore/rex-agent-restore.fish),
which does the same with fish's prompt events. One difference: to resume, it
has Rex type the command into the pane rather than run it from the prompt
hook, so the agent gets its own job and normal terminal settings. Running it
from the hook doesn't work in fish (see
[fish-shell#13104](https://github.com/fish-shell/fish-shell/issues/13104)).

**Rex**: `~/.config/rex/init.lua`. Appends:
```lua
-- >>> rex-agent-restore >>>
local ok_rar, rar = pcall(require, "rex_agent_restore")
if ok_rar and type(rar) == "table" then rar.setup({ bin = "/opt/homebrew/bin/rex-agent-restore" }) end
-- <<< rex-agent-restore <<<
```
It also links `~/.config/rex/rex_agent_restore.lua` to
[the module](share/rex-agent-restore/rex-agent-restore.lua). The module adds
the three palette actions.

</details>

### What `capture` and `import-herdr` read

Moving your open chats into Rex means finding out which chat each agent is in.
These two commands only read, and never change, another tool's files:

- **`capture`**:
  - For each agent running in a Rex pane, it reads Claude Code's
    `~/.claude/sessions/<pid>.json`, which holds that process's chat ID.
    It skips panes where Rex has already chosen and trusted the agent.
  - For Codex, it reads the thread list in `~/.codex/state_*.sqlite`.
  - For oh-my-pi, it asks `lsof` which chat file under
    `~/.omp/agent/sessions/` the process has open.
  - For Antigravity CLI, it asks `lsof` which log under
    `~/.gemini/antigravity-cli/log/` the process has open, and reads the
    last chat that log says it opened.
  - It reads one variable, `REX_AGENT_RESTORE_SHELL_TOKEN`, from the agent's
    environment. That tells the shell integration the agent is its own.
- **`import-herdr`**: reads `~/.config/herdr/session.json` to get your
  workspaces, tabs, splits, and each pane's chat ID.

## Use

There's nothing to do: restart Rex and your chats come back. The Rex command
palette has three actions for doing it by hand:

- **Resume Saved Agent Chats**: resume every saved chat whose pane is at a prompt
- **Resume Saved Agent Chat in This Pane**
- **Forget Saved Agent Chat for This Pane**

From the command line:

```text
rex-agent-restore audit          check live restore coverage and trust reasons
rex-agent-restore list           show saved chats
rex-agent-restore recent         show recent backups by pane
rex-agent-restore capture        save the chats of agents running right now
rex-agent-restore import-herdr   recreate herdr's workspaces in Rex
rex-agent-restore resume         resume this pane's saved chat
rex-agent-restore resume-all     resume every saved chat whose pane is at a prompt
rex-agent-restore forget         forget this pane's saved chat (--all for every pane)
rex-agent-restore doctor         check the setup
```

### Recover chats after a failed restart

If an agent reports an error and returns to the prompt, try
`rex-agent-restore resume` in that pane, or run `rex-agent-restore resume-all`
once for all saved panes. Automatic restores and `resume-all` stagger Codex
launches to avoid starting every process at once.

If the record is missing, run `rex-agent-restore recent` to see backups. The
latest automatic removal per pane is kept in the state folder's `recent/`
directory. This includes clean exits and closed panes found by `prune`.
Records contain the same metadata as active records, including the folder
and chat ID. Backups older than seven days expire on the next cleanup,
`recent` or `recover`. Explicit `forget` commands create no backup.
`forget --all` also clears recent backups.

```sh
rex-agent-restore recover --all    # fill missing records without replacing current ones
rex-agent-restore list             # review the result
rex-agent-restore resume-all       # launch saved chats in panes at a shell prompt
```

For a single chat, use `rex-agent-restore recover PANE_ID` with the short
ID from `recent`. If the old pane is gone, open a new pane, run
`rex-agent-restore recover PANE_ID --here`, then `rex-agent-restore resume`.
Recovery alone never sends commands to a terminal.

## Settings

Put settings in `~/.config/rex-agent-restore/config`, one per line, or set them
as environment variables.

| Setting | Effect |
| --- | --- |
| `REX_AGENT_RESTORE_MODE=auto` | resume on its own (default) |
| `REX_AGENT_RESTORE_MODE=prompt` | type the resume command and wait for you to press Enter |
| `REX_AGENT_RESTORE_MODE=off` | do nothing; use the palette actions instead |
| `REX_AGENT_RESTORE_CODEX_INTERVAL_MS=750` | Codex launch interval in milliseconds for automatic restores and `resume-all`. Set to `0` to disable staggering. |
| `REX_AGENT_RESTORE_<AGENT>_ARGS="..."` | extra arguments for that agent's resume command, e.g. `REX_AGENT_RESTORE_CLAUDE_ARGS="--model opus"` |
| `REX_AGENT_RESTORE_REX_RESUMES=""` | Optional space-separated list of agents to leave to Rex when OSC 7577 is available but no report can be read. Defaults to empty. Explicit rejections keep the fallback. |
| `REX_AGENT_RESTORE_DISABLE=1` | stop saving chats |
| `REX_AGENT_RESTORE_DEBUG=1` | log hook decisions to `~/.local/state/rex-agent-restore/debug.log` |

To bind a key to a palette action, edit the `rar.setup(...)` line in
`~/.config/rex/init.lua`:

```lua
rar.setup({ bin = "/opt/homebrew/bin/rex-agent-restore", keys = { resume_all = "shift+cmd+r" } })
```

## Limits

- **Empty chats can't be resumed.** Most agents don't save a chat until you
  send a message.
- **Startup flags aren't repeated.** The resume command doesn't include the flags
  you first started the agent with. Use the `*_ARGS` settings for flags you
  always want.
- **Some agents only run hooks in trusted folders**, such as Gemini CLI and Grok
  Build. Chats in folders you haven't trusted aren't saved.
- **Panes without a shell aren't resumed.** A pane that runs an agent directly
  (`rex run -- claude`) has no shell to resume the chat.
- **Only zsh, bash and fish resume on their own.** In other shells chats are still
  saved, but don't resume or get forgotten automatically. Use the Rex actions,
  `rex-agent-restore resume`, or `rex-agent-restore forget`.
- **Plugins load when the agent starts.** Restart OpenCode, pi, oh-my-pi or Kilo
  after installing.

## Uninstall

```sh
rex-agent-restore uninstall
brew uninstall rex-agent-restore
```

## Development

```sh
make test       # unit tests, in a throwaway HOME
make test-e2e   # starts a separate, throwaway Rex server, restarts it, checks chats come back
```

The end-to-end test uses its own socket and state folder, so your Rex server and
sessions aren't touched. Release with `scripts/release.sh <version>`, which tags,
pushes, and updates the formula's URL and checksum.

Inspired by [herdr](https://herdr.dev), which restores agent chats the same way,
and [herdr2rex](https://github.com/tornikegomareli/herdr2rex), which showed how
to rebuild herdr workspaces in Rex.

## License

MIT
