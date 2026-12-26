#!/usr/bin/env bash
# Unit tests: install/uninstall, hook decisions, resume commands.
# Runs in a throwaway HOME. Needs bash, jq, and zsh.
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/rex-agent-restore"
tmp_root="${RAR_TEST_TMP:-${TMPDIR:-/tmp}}"
# Normalize the path (no trailing slash, no symlinks) so it matches what
# shells report as the working directory.
T="$(cd "$(mktemp -d "${tmp_root%/}/rar-unit.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
check() { if eval "$2"; then ok "$1"; else bad "$1" "${3:-}"; fi; }

# Isolate everything from the real machine.
export HOME="$T/home"
mkdir -p "$HOME"
unset ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME CLAUDE_CONFIG_DIR CODEX_HOME GROK_HOME REX_CONFIG
unset REX_AGENT_RESTORE_MODE REX_AGENT_RESTORE_DISABLE GROK_SESSION_ID CODEX_THREAD_ID
# Rex sets this in terminals with Program Resume; tests opt in per case.
unset OSC7577_TOKEN REX_AGENT_RESTORE_REX_RESUMES REX_SERVER REX_SESSION REX_BLOCK _REX_AGENT_RESTORE_NATIVE_JOB
unset REX_AGENT_RESTORE_CODEX_INTERVAL_MS
export SHELL=/bin/zsh
export REX_AGENT_RESTORE_STATE_DIR="$T/state"
export REX_AGENT_RESTORE_CONFIG="$T/config"
export _REX_AGENT_RESTORE_STOP_PID=$$
STATE="$REX_AGENT_RESTORE_STATE_DIR/panes"

# Fake agent binaries: symlinks to bash, so `ps` shows the agent's name.
mkdir -p "$T/agents"
for a in claude codex grok-1.0.67-macos-aarch64 node; do ln -s /bin/bash "$T/agents/$a"; done

# run_hook AGENT_PROCESS HINT JSON [ENV...]: run the hook the way an agent does,
# from inside a process named AGENT_PROCESS.
run_hook() {
  local proc="$1" hint="$2" json="$3"
  shift 3
  env "$@" "$T/agents/$proc" -c 'printf "%s" "$1" | /bin/sh -c "\"$2\" hook $3"; true' _ "$json" "$BIN" "$hint"
}

echo "install"
mkdir -p "$HOME/.claude" "$HOME/.codex" "$HOME/.grok"
cat > "$HOME/.claude/settings.json" <<'EOF'
{
  "model": "opus",
  "hooks": {
    "SessionStart": [
      { "hooks": [ { "type": "command", "command": "existing-claude-hook" } ] }
    ],
    "Stop": [ { "hooks": [ { "type": "command", "command": "stop-hook" } ] } ]
  }
}
EOF
cat > "$HOME/.codex/hooks.json" <<'EOF'
{ "hooks": { "SessionStart": [ { "hooks": [ { "type": "command", "command": "codex-existing" } ] } ] } }
EOF
printf 'model = "gpt"\n\n[features]\nmulti_agent = true\n' > "$HOME/.codex/config.toml"
echo '# my zshrc' > "$HOME/.zshrc"
cp "$HOME/.claude/settings.json" "$T/claude.orig"
cp "$HOME/.codex/hooks.json" "$T/codex.orig"

out="$("$BIN" install 2>&1)"
check "install succeeds" '[ $? -eq 0 ]' "$out"
check "claude hook appended after the existing one" \
  '[ "$(jq -r ".hooks.SessionStart | map(.hooks[].command) | join(\",\")" "$HOME/.claude/settings.json")" = "existing-claude-hook,'"'"'$BIN'"'"' hook claude" ]'
check "other claude settings kept" '[ "$(jq -r .model "$HOME/.claude/settings.json")" = opus ] && [ "$(jq -r ".hooks.Stop[0].hooks[0].command" "$HOME/.claude/settings.json")" = stop-hook ]'
check "codex hook appended" '[ "$(jq -r ".hooks.SessionStart | length" "$HOME/.codex/hooks.json")" = 2 ] && jq -e ".hooks.SessionStart[1].hooks[0].command | endswith(\"hook codex\")" "$HOME/.codex/hooks.json" >/dev/null'
out="$("$BIN" doctor 2>&1)"
check "doctor runs cleanly and says Codex still needs approval" '! echo "$out" | grep -q "unbound variable" && echo "$out" | grep -q "Codex: installed, but not approved yet" && echo "$out" | grep -q "and approve .Rex Agent Restore"' "$out"
check "codex hooks feature turned on" 'grep -A3 "^\[features\]" "$HOME/.codex/config.toml" | grep -q "^hooks = true"'
check "codex hook is never approved for you" '! grep -q "hooks.state" "$HOME/.codex/config.toml"'
check "install tells you to approve it in Codex" 'echo "$out" | grep -q "/hooks"' "$out"
check "codex config kept" 'grep -q "^multi_agent = true" "$HOME/.codex/config.toml" && grep -q "^model = \"gpt\"" "$HOME/.codex/config.toml"'
check "grok hook file written" 'jq -e ".hooks.SessionStart[0].hooks[0].command | endswith(\"hook grok\")" "$HOME/.grok/hooks/rex-agent-restore.json" >/dev/null'
check "zshrc sources the integration" 'grep -q "rex-agent-restore.zsh" "$HOME/.zshrc" && head -1 "$HOME/.zshrc" | grep -q "my zshrc"'
check "rex module linked" '[ -L "$HOME/.config/rex/rex_agent_restore.lua" ] && [ -f "$HOME/.config/rex/rex_agent_restore.lua" ]'
check "rex init.lua calls setup" 'grep -q "rar.setup" "$HOME/.config/rex/init.lua"'
if command -v rex >/dev/null 2>&1; then
  out="$(REX_CONFIG="$HOME/.config/rex/init.lua" rex config check 2>&1)"
  check "rex accepts the config and finds 3 actions" 'echo "$out" | grep -q "^actions: 3$"' "$out"
fi
check "backup made" '[ -f "$HOME/.claude/settings.json.bak-rex-agent-restore" ]'

cp "$HOME/.claude/settings.json" "$T/claude.1"; cp "$HOME/.codex/hooks.json" "$T/codex.1"
cp "$HOME/.zshrc" "$T/zshrc.1"; cp "$HOME/.codex/config.toml" "$T/toml.1"; cp "$HOME/.config/rex/init.lua" "$T/init.1"
"$BIN" install >/dev/null 2>&1
check "install is idempotent" 'cmp -s "$T/claude.1" "$HOME/.claude/settings.json" && cmp -s "$T/codex.1" "$HOME/.codex/hooks.json" && cmp -s "$T/zshrc.1" "$HOME/.zshrc" && cmp -s "$T/toml.1" "$HOME/.codex/config.toml" && cmp -s "$T/init.1" "$HOME/.config/rex/init.lua"'

# A moved program path replaces the old hook instead of adding a second one.
REX_AGENT_RESTORE_BIN=/elsewhere/rex-agent-restore "$BIN" install >/dev/null 2>&1
check "reinstall from a new path replaces the hook" '[ "$(jq "[.hooks.SessionStart[].hooks[] | select(.command | test(\"hook claude\"))] | length" "$HOME/.claude/settings.json")" = 1 ] && grep -q /elsewhere/ "$HOME/.claude/settings.json"'
"$BIN" install >/dev/null 2>&1

# Symlinked dotfiles stay symlinks.
mkdir -p "$T/dotfiles"; mv "$HOME/.zshrc" "$T/dotfiles/zshrc"; ln -s "$T/dotfiles/zshrc" "$HOME/.zshrc"
"$BIN" uninstall >/dev/null 2>&1
check "uninstall keeps a symlinked zshrc a symlink" '[ -L "$HOME/.zshrc" ]'
check "uninstall removes the zsh block" '! grep -q rex-agent-restore "$HOME/.zshrc"'
check "uninstall restores claude settings" '[ "$(jq -S . "$T/claude.orig")" = "$(jq -S . "$HOME/.claude/settings.json")" ]'
check "uninstall restores codex hooks" '[ "$(jq -S . "$T/codex.orig")" = "$(jq -S . "$HOME/.codex/hooks.json")" ]'
check "uninstall removes grok hook" '[ ! -e "$HOME/.grok/hooks/rex-agent-restore.json" ]'
check "uninstall removes rex block and link" '! grep -q rex-agent-restore "$HOME/.config/rex/init.lua" && [ ! -e "$HOME/.config/rex/rex_agent_restore.lua" ]'

rm -rf "$HOME"; mkdir -p "$HOME"
"$BIN" install --agents claude --no-shell --no-rex >/dev/null 2>&1
check "install creates a missing settings file" 'jq -e ".hooks.SessionStart[0].hooks[0].command" "$HOME/.claude/settings.json" >/dev/null'
check "--no-shell leaves zshrc alone" '[ ! -e "$HOME/.zshrc" ]'

rm -rf "$HOME"; mkdir -p "$HOME"
out="$("$BIN" install --agents claude --shell zsh,bash --no-rex 2>&1)"
check "--shell zsh,bash sets up both" 'grep -q "rex-agent-restore.zsh" "$HOME/.zshrc" && grep -q "rex-agent-restore.bash" "$HOME/.bashrc"'
check "the reload hint is shown once" '[ "$(echo "$out" | grep -c "exec \$SHELL")" = 1 ]' "$out"
"$BIN" uninstall >/dev/null 2>&1
check "uninstall removes every shell block" '! grep -q rex-agent-restore "$HOME/.zshrc" && ! grep -q rex-agent-restore "$HOME/.bashrc"'

rm -rf "$HOME"; mkdir -p "$HOME"
out="$(SHELL=/opt/homebrew/bin/nu "$BIN" install --agents claude --no-rex 2>&1)"; rc=$?
check "an unsupported login shell still installs" "[ $rc = 0 ]" "$out"
check "an unsupported login shell gets no zshrc or bashrc" '[ ! -e "$HOME/.zshrc" ] && [ ! -e "$HOME/.bashrc" ]' "$out"
check "an unsupported login shell is reported" 'echo "$out" | grep -q "unsupported shell: nu"' "$out"
check "an unsupported login shell isn't told to reload its shell" '! echo "$out" | grep -q "load the shell part"' "$out"
rm -rf "$HOME"; mkdir -p "$HOME"
SHELL=/bin/bash "$BIN" install --agents claude --no-rex >/dev/null 2>&1
check "a bash login shell gets a bashrc block" 'grep -q "rex-agent-restore.bash" "$HOME/.bashrc" && [ ! -e "$HOME/.zshrc" ]'
rm -rf "$HOME"; mkdir -p "$HOME"
out="$(SHELL='' "$BIN" install --agents claude --no-rex 2>&1)"
check "no \$SHELL skips the shell part without calling it unsupported" 'echo "$out" | grep -q "skipped" && ! echo "$out" | grep -q "unsupported" && ! echo "$out" | grep -q "load the shell part" && [ ! -e "$HOME/.zshrc" ]' "$out"
out="$(SHELL='' "$BIN" install --agents claude --shell bash --no-rex 2>&1)"
check "no \$SHELL is named in the reload hint" 'echo "$out" | grep -q "your login shell (not set)"' "$out"
rm -rf "$HOME"; mkdir -p "$HOME"
FC="$HOME/.config/fish/conf.d/rex-agent-restore.fish"
SHELL=/opt/homebrew/bin/fish "$BIN" install --agents claude --no-rex >/dev/null 2>&1
check "a fish login shell gets a conf.d file" 'grep -q "source .*rex-agent-restore.fish" "$FC" && [ ! -e "$HOME/.zshrc" ]'
command -v fish >/dev/null 2>&1 && check "the fish conf.d file is valid fish" 'fish -n "$FC"'
cp "$FC" "$T/fish.1"
out="$(SHELL=/opt/homebrew/bin/fish "$BIN" install --agents claude --no-rex 2>&1)"
check "fish install is idempotent" 'cmp -s "$T/fish.1" "$FC" && echo "$out" | grep -q "already set up: $FC"' "$out"
"$BIN" uninstall >/dev/null 2>&1
check "uninstall removes the fish conf.d file" '[ ! -e "$FC" ]'
check "uninstall keeps the fish conf.d folder" '[ -d "$(dirname "$FC")" ]'
check "shell-init fish sources the fish file" '"$BIN" shell-init fish | grep -q "rex-agent-restore.fish"'
rm -rf "$HOME"; mkdir -p "$HOME"
out="$("$BIN" install --agents claude --shell bash --no-rex 2>&1)"
check "exec \$SHELL isn't suggested when the login shell wasn't set up" 'echo "$out" | grep -q "New bash shells load the shell part; your login shell (zsh)" && ! echo "$out" | grep -q "exec \$SHELL"' "$out"
out="$("$BIN" install --agents claude --dry-run --no-rex 2>&1)"
check "a dry run isn't told to reload its shell" '! echo "$out" | grep -q "load the shell part"' "$out"

rm -rf "$HOME"; mkdir -p "$HOME/.codex"
printf '[features]\nhooks = false\n' > "$HOME/.codex/config.toml"
out="$("$BIN" install --agents codex --no-shell --no-rex 2>&1)"
check "codex hooks=false is reported, not changed" 'echo "$out" | grep -q warning && grep -q "hooks = false" "$HOME/.codex/config.toml"'

out="$("$BIN" install --dry-run --agents claude 2>&1)"
check "dry run changes nothing" '[ ! -e "$HOME/.claude/settings.json" ] && [ ! -e "$HOME/.zshrc" ]'

echo "install: upgrading an existing hook"
rm -rf "$HOME"; mkdir -p "$HOME/.codex"
jq -n --arg old "'$BIN' hook codex" '{hooks: {SessionStart: [
  {hooks: [{type: "command", command: "first"}]},
  {hooks: [{type: "command", command: $old, timeout: 10}]},
  {hooks: [{type: "command", command: "added-later"}]} ]}}' > "$HOME/.codex/hooks.json"
"$BIN" install --agents codex --no-shell --no-rex >/dev/null 2>&1
check "codex hook is named in /hooks (statusMessage)" 'jq -e ".hooks.SessionStart[1].hooks[0].statusMessage | startswith(\"Rex Agent Restore\")" "$HOME/.codex/hooks.json" >/dev/null'
check "an older hook is updated where it is, not moved or duplicated" '[ "$(jq -c "[.hooks.SessionStart[].hooks[0].command | sub(\".*/\"; \"\")]" "$HOME/.codex/hooks.json")" = "[\"first\",\"rex-agent-restore'"'"' hook codex\",\"added-later\"]" ]' "$(jq -c . "$HOME/.codex/hooks.json")"

echo "codex approval status (read-only)"
HJ="$HOME/.codex/hooks.json"; CT="$HOME/.codex/config.toml"
want="sha256:$(jq -cSj '.hooks.SessionStart[1].hooks[0] | {event_name: "session_start", hooks: [{type: "command", command: .command, timeout: .timeout, async: false, statusMessage: .statusMessage}]}' "$HJ" | shasum -a 256 | cut -c1-64)"
printf '[hooks.state."%s:session_start:1:0"]\ntrusted_hash = "%s"\n' "$HJ" "$want" >> "$CT"
out="$("$BIN" doctor 2>&1)"
check "doctor: approved hook shows as installed" 'echo "$out" | grep -q "Codex: installed$"' "$out"
sed -i '' "s/$want/sha256:0000/" "$CT"
out="$("$BIN" doctor 2>&1)"
check "doctor: hook changed since approval is reported" 'echo "$out" | grep -q "changed since you approved it"' "$out"
cp "$CT" "$CT.before"; "$BIN" install --agents codex --no-shell --no-rex >/dev/null 2>&1
check "install never writes an approval" 'cmp -s "$CT.before" "$CT"'

echo "install: every agent"
rm -rf "$HOME"; mkdir -p "$HOME"
for d in .claude .codex .grok .gemini .copilot .cursor .factory .gemini/config .config/devin .kimi-code .qoder .qwen .letta .config/opencode .pi/agent .omp/agent .config/kilo; do mkdir -p "$HOME/$d"; done
echo '{"theme":"dark"}' > "$HOME/.gemini/settings.json"
echo '{"version":1,"hooks":{"sessionStart":[{"command":"other"}]}}' > "$HOME/.cursor/hooks.json"
echo '{"SessionStart":[{"hooks":[{"type":"command","command":"other"}]}]}' > "$HOME/.factory/hooks.json"
echo '{"other-hook":{"SessionStart":[{"type":"command","command":"x"}]}}' > "$HOME/.gemini/config/hooks.json"
printf 'default_model = "k2"\n' > "$HOME/.kimi-code/config.toml"
for f in "$HOME/.gemini/settings.json" "$HOME/.cursor/hooks.json" "$HOME/.factory/hooks.json" "$HOME/.gemini/config/hooks.json" "$HOME/.kimi-code/config.toml"; do cp "$f" "$f.orig"; done
out="$("$BIN" install --no-shell --no-rex 2>&1)"
check "install finds all 17 agents" '[ "$(echo "$out" | grep -c "^  [A-Za-z]")" -ge 17 ]' "$out"
check "gemini: hook with matcher and ms timeout" 'jq -e ".theme == \"dark\" and .hooks.SessionStart[0].matcher == \"*\" and .hooks.SessionStart[0].hooks[0].timeout == 5000 and (.hooks.SessionStart[0].hooks[0].command | endswith(\"hook gemini\"))" "$HOME/.gemini/settings.json" >/dev/null'
check "copilot: own hook file with bash key" 'jq -e ".version == 1 and (.hooks.SessionStart[0].bash | endswith(\"hook copilot\"))" "$HOME/.copilot/hooks/rex-agent-restore.json" >/dev/null'
check "cursor: flat sessionStart entry added after others" 'jq -e ".version == 1 and .hooks.sessionStart[0].command == \"other\" and (.hooks.sessionStart[1].command | endswith(\"hook cursor\"))" "$HOME/.cursor/hooks.json" >/dev/null'
check "droid: uses hooks.json when it exists" 'jq -e "(.SessionStart[1].hooks[0].command | endswith(\"hook droid\"))" "$HOME/.factory/hooks.json" >/dev/null && [ ! -e "$HOME/.factory/settings.json" ]'
check "antigravity: named entry with SessionStart and PreInvocation" 'jq -e "has(\"other-hook\") and (.\"rex-agent-restore\".SessionStart[0].command | endswith(\"hook antigravity\")) and (.\"rex-agent-restore\".PreInvocation | length) == 1" "$HOME/.gemini/config/hooks.json" >/dev/null'
check "devin: hook in config.json" 'jq -e ".hooks.SessionStart[0].hooks[0].command | endswith(\"hook devin\")" "$HOME/.config/devin/config.json" >/dev/null'
check "kimi: TOML hook with only the allowed keys" 'grep -q "^\[\[hooks\]\]$" "$HOME/.kimi-code/config.toml" && grep -q "^event = \"SessionStart\"$" "$HOME/.kimi-code/config.toml" && grep -q "^command = \"'"'"'.*hook kimi\"$" "$HOME/.kimi-code/config.toml" && grep -q "^default_model" "$HOME/.kimi-code/config.toml"' "$(cat "$HOME/.kimi-code/config.toml")"
check "qoder, qwen: hooks in settings.json" 'jq -e ".hooks.SessionStart[0].hooks[0].command | endswith(\"hook qoder\")" "$HOME/.qoder/settings.json" >/dev/null && jq -e ".hooks.SessionStart[0].hooks[0].command | endswith(\"hook qwen\")" "$HOME/.qwen/settings.json" >/dev/null'
check "letta: quiet hook with ms timeout" 'jq -e ".hooks.SessionStart[0].hooks[0] | .quiet == true and .timeout == 10000" "$HOME/.letta/settings.json" >/dev/null'
check "plugins written with this program's path" 'grep -qF "\"$BIN\"" "$HOME/.config/opencode/plugins/rex-agent-restore/tui.js" && grep -qF "\"$BIN\"" "$HOME/.pi/agent/extensions/rex-agent-restore.ts" && grep -qF "\"$BIN\"" "$HOME/.omp/agent/extensions/rex-agent-restore-omp.ts" && grep -qF "\"$BIN\"" "$HOME/.config/kilo/plugin/rex-agent-restore.js" && ! grep -rq __REX_AGENT_RESTORE_BIN__ "$HOME/.config" "$HOME/.pi" "$HOME/.omp"'
if command -v node >/dev/null 2>&1; then
  check "plugins are valid JavaScript" 'node --check "$HOME/.config/opencode/plugins/rex-agent-restore/tui.js" && node --check "$HOME/.config/kilo/plugin/rex-agent-restore.js"'
fi
out="$("$BIN" install --no-shell --no-rex 2>&1)"
check "every agent install is idempotent" '[ "$(echo "$out" | grep -c "already set up")" -ge 17 ]' "$out"
"$BIN" uninstall >/dev/null 2>&1
for f in "$HOME/.gemini/settings.json" "$HOME/.cursor/hooks.json" "$HOME/.factory/hooks.json" "$HOME/.gemini/config/hooks.json"; do
  check "uninstall restores $(basename "$(dirname "$f")")/$(basename "$f")" '[ "$(jq -S . "$f.orig")" = "$(jq -S . "$f")" ]' "$(cat "$f")"
done
check "uninstall restores kimi config" 'cmp -s "$HOME/.kimi-code/config.toml.orig" "$HOME/.kimi-code/config.toml"' "$(cat "$HOME/.kimi-code/config.toml")"
check "uninstall removes plugins and own files" '[ ! -e "$HOME/.config/opencode/plugins/rex-agent-restore" ] && [ ! -e "$HOME/.pi/agent/extensions/rex-agent-restore.ts" ] && [ ! -e "$HOME/.copilot/hooks/rex-agent-restore.json" ]'
check "nothing of ours is left anywhere" '! grep -rlE "rex-agent-restore.? hook" "$HOME" --include="*.json" --include="*.toml" --exclude="*.bak-rex-agent-restore" 2>/dev/null | grep -q .'
rm -rf "$HOME"; mkdir -p "$HOME"
out="$("$BIN" install --agents pi --no-shell --no-rex 2>&1)"
check "plugins skip agents whose folder doesn't exist" 'echo "$out" | grep -q "doesn.t exist yet" && [ ! -e "$HOME/.pi" ]' "$out"

echo "hook"
B1=block:01a1aaaa-0000-7000-8000-000000000001
F1="$STATE/01a1aaaa-0000-7000-8000-000000000001.json"
CWD="$T/my proj's \"dir\""
mkdir -p "$CWD"
json() { jq -cn --arg e "$1" --arg s "$2" --arg c "$CWD" --arg src "${3:-startup}" '{hook_event_name:$e, session_id:$s, cwd:$c, source:$src}'; }

out="$(run_hook claude claude "$(json SessionStart abc-1)" REX_BLOCK=$B1 REX_SESSION=session:s1 REX_SERVER=unix:///x REX_AGENT_RESTORE_SHELL_TOKEN=tok1)"
check "hook prints nothing" '[ -z "$out" ]' "$out"
check "claude chat recorded" '[ "$(jq -r .agent "$F1")/$(jq -r .chat_id "$F1")" = claude/abc-1 ]'
check "record keeps pane, session, server, token, folder" '[ "$(jq -r "[.block_id,.rex_session,.rex_server,.shell_token,.cwd]|join(\"|\")" "$F1")" = "$B1|session:s1|unix:///x|tok1|$CWD" ]'
check "record is compact JSON with the token pattern the shell looks for" 'grep -q "\"shell_token\":\"tok1\"" "$F1"'

run_hook claude claude "$(json SessionStart abc-2 clear)" REX_BLOCK=$B1 REX_AGENT_RESTORE_SHELL_TOKEN=tok1
check "a new chat in the same pane replaces the record" '[ "$(jq -r .chat_id "$F1")" = abc-2 ]'

run_hook claude claude "$(json Stop abc-3)" REX_BLOCK=$B1
check "other events are ignored" '[ "$(jq -r .chat_id "$F1")" = abc-2 ]'

run_hook claude claude "$(jq -cn '{hook_event_name:"SessionStart", session_id:"sub-1", agent_id:"a1"}')" REX_BLOCK=$B1
check "subagents are ignored" '[ "$(jq -r .chat_id "$F1")" = abc-2 ]'

# claude -> shell -> claude -p (an agent started by another agent's tool)
cat > "$T/nested.sh" <<'EOF'
# $1 inner agent, $2 event json, $3 bin
/bin/sh -c '"$0" -c "printf \"%s\" \"\$0\" | /bin/sh -c \"\\\"\$1\\\" hook claude\"; true" "$1" "$2"; true' "$1" "$2" "$3"
EOF
env REX_BLOCK=$B1 "$T/agents/claude" "$T/nested.sh" "$T/agents/claude" "$(json SessionStart nested-1)" "$BIN"
# A launcher that starts a copy of itself counts as one agent.
env REX_BLOCK=$B1 "$T/agents/claude" -c '"$1" -c "printf \"%s\" \"\$0\" | /bin/sh -c \"\\\"\$1\\\" hook claude\"; true" "$2" "$3"; true' _ "$T/agents/claude" "$(json SessionStart launcher-1)" "$BIN"
check "an agent's launcher and the agent count once" '[ "$(jq -r .chat_id "$F1")" = launcher-1 ]'
run_hook claude claude "$(json SessionStart abc-2 clear)" REX_BLOCK=$B1 REX_AGENT_RESTORE_SHELL_TOKEN=tok1
env REX_BLOCK=$B1 "$T/agents/claude" "$T/nested.sh" "$T/agents/claude" "$(json SessionStart nested-1)" "$BIN"
check "nested agents are ignored" '[ "$(jq -r .chat_id "$F1")" = abc-2 ]'

rm -f "$F1"
run_hook grok-1.0.67-macos-aarch64 claude "$(jq -cn --arg c "$CWD" '{hookEventName:"session_start", sessionId:"payload-id", cwd:$c}')" REX_BLOCK=$B1 GROK_SESSION_ID=grok-env-id
check "grok running a Claude-settings hook is recorded as grok" '[ "$(jq -r .agent "$F1")" = grok ]'
check "grok uses GROK_SESSION_ID" '[ "$(jq -r .chat_id "$F1")" = grok-env-id ]'

rm -f "$F1"
run_hook codex codex "$(json SessionStart codex-1)" REX_BLOCK=$B1 CODEX_THREAD_ID=other-thread
check "codex chat started inside another codex chat is ignored" '[ ! -e "$F1" ]'
run_hook codex codex "$(json SessionStart codex-1)" REX_BLOCK=$B1 CODEX_THREAD_ID=codex-1
check "codex chat recorded" '[ "$(jq -r .agent "$F1")/$(jq -r .chat_id "$F1")" = codex/codex-1 ]'
if command -v sqlite3 >/dev/null 2>&1; then
  parent=019abcde-1234-7890-8123-123456789abc
  child=019abcde-1234-7890-8123-123456789def
  mkdir -p "$HOME/.codex"
  sqlite3 "$HOME/.codex/state_5.sqlite" "create table threads(id text, attached_thread_parent_id text);
    insert into threads values('$parent',null),('$child','$parent');"
  run_hook codex codex "$(json SessionStart "$parent")" REX_BLOCK=$B1
  run_hook codex codex "$(json SessionStart "$child" compact)" REX_BLOCK=$B1
  check "compacting an attached Codex chat preserves its parent" '[ "$(jq -r .chat_id "$F1")" = "$parent" ]'
  run_hook codex codex "$(json SessionStart "$child" resume)" REX_BLOCK=$B1
  check "explicit resume can still open the attached chat" '[ "$(jq -r .chat_id "$F1")" = "$child" ]'
fi

rm -f "$F1"
run_hook node claude "$(json SessionStart via-node)" REX_BLOCK=$B1
check "unknown process name falls back to the hook's agent" '[ "$(jq -r .agent "$F1")" = claude ]'

rm -f "$F1"
run_hook claude claude "$(json SessionStart outside)" REX_BLOCK=
check "outside Rex nothing is recorded" '[ ! -e "$F1" ]'
run_hook claude claude "not json" REX_BLOCK=$B1
check "bad input is ignored" '[ ! -e "$F1" ]'
run_hook claude claude "$(json SessionStart x)" REX_BLOCK=block:../../etc
check "unsafe pane IDs are ignored" '[ -z "$(ls "$STATE" 2>/dev/null)" ]'
echo 'REX_AGENT_RESTORE_DISABLE=1' > "$REX_AGENT_RESTORE_CONFIG"
run_hook claude claude "$(json SessionStart disabled)" REX_BLOCK=$B1
check "REX_AGENT_RESTORE_DISABLE in the config file turns recording off" '[ ! -e "$F1" ]'
rm -f "$REX_AGENT_RESTORE_CONFIG"

echo "hook: other agents"
for a in gemini-node letta agy cursor-agent node; do :; done
ln -s /bin/bash "$T/agents/letta"; ln -s /bin/bash "$T/agents/agy"; ln -s /bin/bash "$T/agents/cursor-agent"
rm -f "$F1"
# Gemini runs under node; it's recognized from its command line.
env REX_BLOCK=$B1 "$T/agents/node" -c 'printf "%s" "$1" | /bin/sh -c "\"$2\" hook gemini"; true' /x/@google/gemini-cli/dist/index.js "$(json SessionStart gem-1)" "$BIN"
check "gemini under node is recognized" '[ "$(jq -r .agent "$F1")/$(jq -r .chat_id "$F1")" = gemini/gem-1 ]'
rm -f "$F1"
run_hook letta letta "$(jq -cn --arg c "$CWD" '{event_type:"SessionStart", agent_id:"agent-7", conversation_id:"conv-9", working_directory:$c}')" REX_BLOCK=$B1
check "letta: agent_id isn't treated as a subagent; conversation recorded" '[ "$(jq -r .chat_id "$F1")" = conv-9 ] && [ "$(jq -r .cwd "$F1")" = "$CWD" ]'
run_hook letta letta "$(jq -cn '{event_type:"SessionStart", agent_id:"agent-7", conversation_id:"default"}')" REX_BLOCK=$B1
check "letta: default conversation keeps its agent" '[ "$(jq -r .chat_id "$F1")" = default:agent-7 ]'
check "letta: resume uses --conversation default --agent" '[ "$(REX_BLOCK=$B1 "$BIN" resume-command | sed "s/.* && //")" = "letta --conversation default --agent '"'"'agent-7'"'"'" ]'
rm -f "$F1"
out="$(run_hook agy antigravity "$(jq -cn --arg c "$CWD" '{conversationId:"agy-1", workspacePaths:[$c]}')" REX_BLOCK=$B1)"
check "antigravity: hook prints {} as required" '[ "$out" = "{}" ]' "$out"
check "antigravity: conversation and workspace recorded" '[ "$(jq -r .chat_id "$F1")" = agy-1 ] && [ "$(jq -r .cwd "$F1")" = "$CWD" ]'
run_hook agy antigravity "$(jq -cn '{hookEventName:"PreInvocation", conversationId:"agy-2"}')" REX_BLOCK=$B1 >/dev/null
check "antigravity: PreInvocation updates the conversation" '[ "$(jq -r .chat_id "$F1")" = agy-2 ]'
rm -f "$F1"
run_hook cursor-agent cursor "$(jq -cn --arg c "$CWD" '{hook_event_name:"sessionStart", session_id:"cur-1", workspace_roots:[$c], is_background_agent:true}')" REX_BLOCK=$B1
check "cursor: background agents are ignored" '[ ! -e "$F1" ]'
run_hook cursor-agent cursor "$(jq -cn --arg c "$CWD" '{hook_event_name:"sessionStart", session_id:"cur-1", workspace_roots:[$c]}')" REX_BLOCK=$B1
check "cursor: chat recorded with its workspace" '[ "$(jq -r .chat_id "$F1")" = cur-1 ] && [ "$(jq -r .cwd "$F1")" = "$CWD" ]'
rm -f "$F1"
run_hook node cursor "$(json sessionStart ide-1)" REX_BLOCK=$B1
check "cursor: the Cursor app's hooks are ignored" '[ ! -e "$F1" ]'
run_hook claude gemini "$(json SessionStart mismatch)" REX_BLOCK=$B1
check "an agent's hook inside a different agent is ignored" '[ ! -e "$F1" ]'

echo "resume commands"
mkdir -p "$T/fakebin"
for a in claude codex grok; do printf '#!/bin/sh\nexit 0\n' > "$T/fakebin/$a"; chmod +x "$T/fakebin/$a"; done
export PATH="$T/fakebin:$PATH"
run_hook claude claude "$(json SessionStart "id'with quote")" REX_BLOCK=$B1
cmd="$(REX_BLOCK=$B1 "$BIN" resume-command)"
check "resume command survives quotes in the folder and ID" '[ "$(eval "printf \"%s\\n\" $(printf "%s" "$cmd" | sed "s/^cd -- //; s/ && claude --resume / /")" | tr "\n" "|")" = "$CWD|id'"'"'with quote|" ]' "$cmd"
cmd="$(REX_BLOCK=$B1 REX_AGENT_RESTORE_CLAUDE_ARGS='--model opus' "$BIN" resume-command)"
check "extra resume arguments are added" 'case "$cmd" in *" --model opus") true ;; *) false ;; esac' "$cmd"
plan="$(REX_BLOCK=$B1 "$BIN" restore-plan)"
check "restore plan has mode, description, command" '[ "$(printf "%s\n" "$plan" | sed -n 1p)" = auto ] && printf "%s\n" "$plan" | sed -n 3p | grep -q "claude --resume"'
plan="$(REX_BLOCK=$B1 REX_AGENT_RESTORE_MODE=prompt "$BIN" restore-plan)"
check "restore plan reports prompt mode" '[ "$(printf "%s\n" "$plan" | sed -n 1p)" = prompt ]'
run_hook codex codex "$(json SessionStart cx)" REX_BLOCK=$B1
check "codex resume command" '[ "$(REX_BLOCK=$B1 "$BIN" resume-command | sed "s/.* && //")" = "codex resume '"'"'cx'"'"'" ]'
run_hook grok-1.0.67-macos-aarch64 grok "$(json SessionStart gx)" REX_BLOCK=$B1
check "grok resume command" '[ "$(REX_BLOCK=$B1 "$BIN" resume-command | sed "s/.* && //")" = "grok --resume '"'"'gx'"'"'" ]'
rm -f "$T/fakebin/grok"
check "no plan when the agent isn't installed" '! REX_BLOCK=$B1 PATH="$T/fakebin:/usr/bin:/bin" "$BIN" restore-plan >/dev/null 2>&1'

echo "Program Resume"
B9=block:01a1aaaa-0000-7000-8000-000000000009
F9="$STATE/${B9#block:}.json"
backup9="$T/state/recent/${B9#block:}.json"
cat > "$T/fakebin/rex" <<'EOF'
#!/bin/sh
case "$*" in
  *' ls --json') echo '{"sessions":[{"session_id":"session:a","label":"Test"}]}' ;;
  *' block ls '*) echo '{"blocks":[{"block_id":"block:01a1aaaa-0000-7000-8000-000000000009"}]}' ;;
  *' program_resume_records')
    [ "${REPORT:-}" != fail ] || exit 1
    printf '%s\n' "${REPORT:-}" ;;
  *' process') echo '{"foreground":{"name":"zsh"}}' ;;
  *' send '*) echo sent >> "$HOME/sent" ;;
esac
EOF
chmod +x "$T/fakebin/rex"
trusted='{"records":[{"program":"codex","chosen":true,"trusted":true,"command":["codex","resume","sensitive"],"env":{"key":"sensitive"}}]}'
rejected='{"records":[{"program":"codex","chosen":true,"untrusted_reason":"no_rule","command":["/private/sensitive/codex","resume","sensitive"]}]}'
run_hook claude claude "$(json SessionStart rx-1)" REX_BLOCK=$B9 OSC7577_TOKEN=t REPORT='{"records":[]}'
check "token alone never cedes a chat to Rex" '[ "$(jq -r .chat_id "$F9")" = rx-1 ]'
run_hook claude claude "$(json SessionStart rx-2)" REX_BLOCK=$B9 OSC7577_TOKEN=t REPORT='{"records":[{"program":"claude","chosen":true,"trusted":true}]}'
check "a trusted Claude chat remains recoverable" '[ ! -e "$F9" ] && [ "$(jq -r .chat_id "$backup9")" = rx-2 ]'
run_hook codex codex "$(json SessionStart native)" REX_BLOCK=$B9 REPORT="$trusted"
check "trusted Codex uses Rex even when its hook lacks the token" '[ ! -e "$F9" ] && [ "$(jq -r .chat_id "$backup9")" = native ]'
run_hook codex codex "$(json SessionStart fallback)" REX_BLOCK=$B9 REPORT="$rejected" OSC7577_TOKEN=t REX_AGENT_RESTORE_REX_RESUMES=codex
check "chosen but rejected Codex stays active even with an opt-in" '[ "$(jq -r .chat_id "$F9")" = fallback ]'
export REX_AGENT_RESTORE_CODEX_INTERVAL_MS=0
for report in fail nonsense '{"records":[]}' "$rejected" '{"records":[{"program":"codex","chosen":false,"trusted":true}]}' '{"records":[{"program":"claude","chosen":true,"trusted":true}]}' ; do
  plan="$(REPORT="$report" "$BIN" restore-plan "$B9")"
  check "missing, unsupported, rejected or unrelated reports keep fallback" 'echo "$plan" | grep -q "codex resume" && [ -f "$F9" ]' "$plan"
done
out="$(REPORT="$rejected" "$BIN" audit --json)"
summary="$(jq -r '.[0] | [.owner,.native,.reason,.absolute_path,.saved] | join(",")' <<< "$out")"
check "audit shows fallback and explains absolute path rejection" "[ '$summary' = 'restore,untrusted,no_rule,true,true' ]" "$out"
check "audit redacts arguments and paths" '[[ "$out" != *sensitive* ]]'
uuid=019abcde-1234-7890-8123-123456789abc
different="${rejected//sensitive/$uuid}"
out="$(REPORT="$different" "$BIN" audit --json)"
check "audit flags a stale chat without exposing the reported ID" '[[ "$out" != *"$uuid"* ]] && jq -e '\''.[0] | .matches == false and .owner == "mismatch"'\'' <<< "$out" >/dev/null' "$out"
run_hook codex codex "$(json SessionStart "$uuid")" REX_BLOCK=$B9 REPORT="$different"
out="$(REPORT="$different" "$BIN" audit --json)"
check "audit verifies the fallback chat against a reported Codex ID" 'jq -e '\''.[0] | .matches == true and .owner == "restore"'\'' <<< "$out" >/dev/null' "$out"
run_hook codex codex "$(json SessionStart fallback)" REX_BLOCK=$B9 REPORT="$rejected"
out="$(REPORT="$trusted" "$BIN" audit)"
check "audit is read-only and redacts secrets" '[[ "$out" = *trusted* && "$out" != *sensitive* && -e "$F9" && ! -e "$HOME/sent" ]]' "$out"
out="$(REPORT="$trusted" "$BIN" resume "$B9")"
check "manual restore skips trusted panes" '[[ "$out" = *skipped* && ! -e "$HOME/sent" ]]'
plan="$(REPORT="$trusted" "$BIN" restore-plan "$B9")"
check "late native trust suppresses a saved plan and keeps a backup" '[ -z "$plan" ] && [ ! -e "$F9" ] && grep -q fallback "$backup9"'
out="$(REPORT="$rejected" "$BIN" audit --json)"
check "a backup alone does not cover a rejected report" 'jq -e '\''.[0] | .backup and (.saved | not) and .owner == "uncovered"'\'' <<< "$out" >/dev/null' "$out"
run_hook claude claude "$(json SessionStart rx-3)" REX_BLOCK=$B9 OSC7577_TOKEN=t REX_AGENT_RESTORE_REX_RESUMES=claude REPORT=fail
check "explicit delegation remains available on older servers" '[ ! -e "$F9" ] && grep -q rx-3 "$backup9"'
run_hook codex codex "$(json SessionStart pending)" REX_BLOCK=$B9 REPORT=fail
out="$(REX_BLOCK=$B9 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ROOT/share/rex-agent-restore/rex-agent-restore.zsh'; rex_argv=(codex resume pending); rex_fallback_job=0; _rex_agent_restore_precmd" 2>&1)"
check "a queued native job wins before the first report" '[[ "$out" != *resuming* && ! -e "$F9" ]] && grep -q pending "$backup9"' "$out"
run_hook codex codex "$(json SessionStart queued-bash)" REX_BLOCK=$B9 REPORT=fail
out="$(REX_BLOCK=$B9 _REX_AGENT_RESTORE_OWNER='' bash --norc -i -c "source '$ROOT/share/rex-agent-restore/rex-agent-restore.bash'; rex_argv=(codex resume pending); rex_fallback_job=0; _rex_agent_restore_prompt" 2>&1)"
check "bash skips a queued native job" '[[ "$out" != *resuming* && ! -e "$F9" ]] && grep -q queued-bash "$backup9"' "$out"
if command -v fish >/dev/null 2>&1; then
  run_hook codex codex "$(json SessionStart queued-fish)" REX_BLOCK=$B9 REPORT=fail
  out="$(REX_BLOCK=$B9 _REX_AGENT_RESTORE_OWNER='' fish --no-config -i -c "source '$ROOT/share/rex-agent-restore/rex-agent-restore.fish'; set rex_argv codex resume pending; set rex_fallback_job 0; _rex_agent_restore_prompt" 2>&1)"
  check "fish skips a queued native job" '[[ "$out" != *resuming* && ! -e "$F9" ]] && grep -q queued-fish "$backup9"' "$out"
fi
rm -f "$F9" "$backup9"
unset REX_AGENT_RESTORE_CODEX_INTERVAL_MS

echo "capture"
# A fake rex that reports one pane running oh-my-pi, and a process holding a
# chat file open the way oh-my-pi does.
cat > "$T/fakebin/rex" <<'EOF'
#!/bin/sh
case "$*" in
  *" ls --json")          printf '{"sessions":[{"session_id":"session:cap"}]}\n' ;;
  *" block ls "*"--json") printf '{"blocks":[{"block_id":"block:%s"}]}\n' "$FAKE_BLOCK" ;;
  *" program_resume_records") [ "${FAKE_NAME:-}" = claude ] || exit 1; echo '{"records":[{"program":"claude","chosen":true,"trusted":true}]}' ;;
  *" block call "*)       printf '{"foreground":{"name":"%s","argv0":"%s","pid":%s,"cwd":"%s"}}\n' "${FAKE_NAME:-omp}" "${FAKE_NAME:-omp}" "$FAKE_PID" "$FAKE_CWD" ;;
esac
EOF
chmod +x "$T/fakebin/rex"
CAPCWD="$T/cap proj"
CAPDIR="$HOME/.omp/agent/sessions/-cap-proj"
CAPCHAT="$CAPDIR/2026-11-10T03-11-16-839Z_01a1c370-4367-751c-9d05-1b7d968b5e13.jsonl"
mkdir -p "$CAPCWD" "$CAPDIR"
printf '{"type":"session","version":3,"id":"01a1c370-4367-751c-9d05-1b7d968b5e13","timestamp":"2026-11-10T03:11:16.839Z","cwd":"%s"}\n' "$CAPCWD" > "$CAPCHAT"
# A subagent's chat sits one level down and must not be picked.
mkdir -p "$CAPDIR/01a1c370-4367-751c-9d05-1b7d968b5e13"
printf '{"type":"session","version":3,"id":"sub-1","timestamp":"2026-11-10T03:18:02.432Z","cwd":"%s"}\n' "$CAPCWD" > "$CAPDIR/01a1c370-4367-751c-9d05-1b7d968b5e13/Sub.jsonl"
/bin/sh -c 'exec 9<"$1"; exec 8<"$2"; sleep 30' _ "$CAPCHAT" "$CAPDIR/01a1c370-4367-751c-9d05-1b7d968b5e13/Sub.jsonl" &
CAP_PID=$!
CAP_BLOCK=01a1cccc-0000-7000-8000-000000000002
CAPF="$STATE/$CAP_BLOCK.json"
out="$(FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$CAP_PID FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: oh-my-pi chat found from the file it keeps open" '[ "$(jq -r ".agent + \" \" + .chat_id" "$CAPF" 2>/dev/null)" = "omp $CAPCHAT" ]' "$out"
check "capture: oh-my-pi record keeps the pane's folder" '[ "$(jq -r .cwd "$CAPF")" = "$CAPCWD" ]'
CAP_BLOCK=01a1cccc-0000-7000-8000-000000000003
out="$(FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$$ FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: oh-my-pi with no chat of its own isn't guessed" 'echo "$out" | grep -q "couldn.t find its chat ID" && [ ! -e "$STATE/$CAP_BLOCK.json" ]' "$out"
kill "$CAP_PID" 2>/dev/null
wait "$CAP_PID" 2>/dev/null
rm -f "$CAPF"
# lsof reports real paths, so a symlinked agent folder must still match.
mkdir -p "$T/omp-real/agent/sessions/-cap-proj"
ln -s "$T/omp-real" "$HOME/.omp-link"
LINKCHAT="$T/omp-real/agent/sessions/-cap-proj/2026-11-10T04-00-00-000Z_01a1c370-0000-7000-8000-000000000009.jsonl"
cp "$CAPCHAT" "$LINKCHAT"
/bin/sh -c 'exec 9<"$1"; sleep 30' _ "$HOME/.omp-link/agent/sessions/-cap-proj/${LINKCHAT##*/}" &
CAP_PID=$!
CAP_BLOCK=01a1cccc-0000-7000-8000-000000000004
CAPF="$STATE/$CAP_BLOCK.json"
out="$(PI_CONFIG_DIR=.omp-link FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$CAP_PID FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: oh-my-pi chat found through a symlinked agent folder" '[ "$(jq -r .chat_id "$CAPF" 2>/dev/null)" = "$LINKCHAT" ]' "$out"
kill "$CAP_PID" 2>/dev/null
wait "$CAP_PID" 2>/dev/null
rm -f "$CAPF" "$HOME/.omp-link"

# Antigravity CLI keeps its own log open; the last chat it streamed is the
# one on screen. A process holding the log open stands in for agy, and its
# log names it the way agy's does.
AGYLOGS="$HOME/.gemini/antigravity-cli/log"
mkdir -p "$AGYLOGS"
agy_log() {   # agy_log FILE PID [CHAT...]: a log as agy writes it
  local f="$1" pid="$2" c
  shift 2
  printf 'I1117 20:14:40.851000      25 server.go:2543] Starting language server process with pid %s\n' "$pid" > "$f"
  for c in "$@"; do
    printf 'I1117 20:14:40.877568       1 common.go:483] Resuming conversation %s\n' "$c" >> "$f"
    printf 'I1117 20:14:40.879025     352 conversation_manager.go:1082] Streaming conversation %s\n' "$c" >> "$f"
    printf 'I1117 20:14:40.880719     352 server.go:1275] Starting conversation update stream for %s\n' "$c" >> "$f"
    # A subagent the chat starts streams too, under its own ID, and must not win.
    printf 'I1117 20:15:02.112040    1419 conversation_manager.go:1419] Streaming subagent updates for %s\n' "$AGYSUB" >> "$f"
    printf 'I1117 20:15:02.112311    1419 server.go:1251] Starting conversation update stream for %s\n' "$AGYSUB" >> "$f"
  done
}
AGYCHAT1=01a1c370-0000-7000-8000-00000000000a
AGYCHAT2=01a1c370-0000-7000-8000-00000000000b
AGYSUB=01a1c370-0000-7000-8000-00000000000c
AGYLOG="$AGYLOGS/cli-20261117_201440.log"
: > "$AGYLOG"
/bin/sh -c 'exec 9<"$1"; sleep 30' _ "$AGYLOG" &
CAP_PID=$!
CAP_BLOCK=01a1cccc-0000-7000-8000-000000000005
CAPF="$STATE/$CAP_BLOCK.json"
agy_log "$AGYLOG" "$CAP_PID" "$AGYCHAT1" "$AGYCHAT2"
out="$(FAKE_NAME=agy FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$CAP_PID FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: Antigravity chat found from the log it keeps open (the last chat wins)" '[ "$(jq -r ".agent + \" \" + .chat_id" "$CAPF" 2>/dev/null)" = "antigravity $AGYCHAT2" ]' "$out"
rm -f "$CAPF"
agy_log "$AGYLOG" "$CAP_PID"
out="$(FAKE_NAME=agy FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$CAP_PID FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: Antigravity with no chat started yet isn't guessed" 'echo "$out" | grep -q "couldn.t find its chat ID" && [ ! -e "$CAPF" ]' "$out"
agy_log "$AGYLOG" 999999 "$AGYCHAT1"
out="$(FAKE_NAME=agy FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$CAP_PID FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: Antigravity log of another process isn't trusted" 'echo "$out" | grep -q "couldn.t find its chat ID" && [ ! -e "$CAPF" ]' "$out"
kill "$CAP_PID" 2>/dev/null
wait "$CAP_PID" 2>/dev/null
# A pane running Claude Code where Rex resumes it is left to Rex.
CAP_BLOCK=01a1cccc-0000-7000-8000-000000000006
out="$(OSC7577_TOKEN=t FAKE_NAME=claude FAKE_BLOCK=$CAP_BLOCK FAKE_PID=$$ FAKE_CWD="$CAPCWD" "$BIN" capture 2>&1)"
check "capture: claude is left to Rex where Rex resumes it" 'echo "$out" | grep -q "left to Rex" && [ ! -e "$STATE/$CAP_BLOCK.json" ]' "$out"

echo "list and forget"
out="$("$BIN" list)"
check "list shows the chat" 'echo "$out" | grep -q gx'
check "list --json is an array" '[ "$("$BIN" list --json | jq length)" = 1 ]'
"$BIN" forget 00000001 >/dev/null
check "forget accepts a short pane ID" '[ ! -e "$F1" ]'

echo "startup failures, staggered launches and recovery"
test_recovery() {
  local file backup mode i
  local REX_AGENT_RESTORE_STATE_DIR REX_BLOCK REX_AGENT_RESTORE_SHELL_TOKEN REX_AGENT_RESTORE_CODEX_INTERVAL_MS
  # Exercise a shared state directory with independent restore processes.
  export REX_AGENT_RESTORE_STATE_DIR="$T/recovery" REX_BLOCK="$B1"
  export REX_AGENT_RESTORE_SHELL_TOKEN=current
  export REX_AGENT_RESTORE_CODEX_INTERVAL_MS=150
  file="$T/recovery/panes/${B1#block:}.json"
  backup="$T/recovery/recent/${B1#block:}.json"
  mkdir -p "$T/recovery/panes"
  jq -cn --arg b "$B1" --arg c "$CWD" '{block_id:$b,agent:"codex",chat_id:"retry-me",cwd:$c,shell_token:"current"}' > "$file"
  "$BIN" finish 1 2>/dev/null
  check "failure disowns a current-shell hook record" '[ "$(jq -r .shell_token "$file")" = "" ] && [ "$(jq -r .chat_id "$file")" = retry-me ]'
  for mode in off prompt; do
    REX_AGENT_RESTORE_MODE=$mode "$BIN" restore-plan >/dev/null
  done
  check "off and prompt modes reserve no slots" '[ ! -e "$T/recovery/codex-slots" ]'
  REX_AGENT_RESTORE_CODEX_INTERVAL_MS=0 "$BIN" restore-plan >/dev/null
  check "interval zero bypasses the queue" '[ ! -e "$T/recovery/codex-slots" ]'
  for i in 1 2 3 4; do
    "$BIN" restore-plan > "$T/plan-$i" &
  done
  wait
  check "simultaneous Codex plans claim different slots" '[ "$(ls "$T/recovery/codex-slots" | wc -l)" -eq 4 ] && [ "$(grep -l retry-me "$T"/plan-* | wc -l)" -eq 4 ]'
  touch -t 202001010000 "$file"
  "$BIN" finish 0
  check "clean exit backs up even an old record" '[ ! -e "$file" ] && "$BIN" recent --json | grep -q retry-me'
  REX_BLOCK=block:new "$BIN" recover 00000001 --here >/dev/null
  check "recover into another pane remaps the record" '[ "$(jq -r .block_id "$T/recovery/panes/new.json")" = block:new ]'
  "$BIN" recover --all >/dev/null
  check "bulk recovery restores missing records" '[ "$(jq -r .chat_id "$file")" = retry-me ]'
  echo '{"chat_id":"newer"}' > "$file"
  "$BIN" recover --all >/dev/null
  check "recovery never overwrites a newer chat" '! "$BIN" recover "$B1" 2>/dev/null && grep -q newer "$file"'
  touch -t 202001010000 "$backup"
  check "expired backups cannot be recovered" '[ "$("$BIN" recent --json)" = "[]" ] && [ ! -e "$backup" ]'
}
test_recovery

echo "zsh integration"
if command -v zsh >/dev/null 2>&1; then
  ZS="$ROOT/share/rex-agent-restore/rex-agent-restore.zsh"
  mkdir -p "$STATE"
  # A record from an earlier shell, as Rex leaves it after a restart.
  jq -cn --arg b $B1 --arg c "$CWD" '{block_id:$b, agent:"claude", chat_id:"old-chat", cwd:$c, shell_token:"old-shell"}' > "$F1"
  printf '#!/bin/sh\necho "fake claude $*" >> "%s"\nexit 0\n' "$T/agent.log" > "$T/fakebin/claude"
  out="$(cd "$T" && REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_precmd; print -r -- \"pwd=\$PWD\"" 2>&1)"
  check "first prompt resumes the saved chat" 'grep -q "fake claude --resume old-chat" "$T/agent.log"' "$out"
  check "resume runs in the saved folder" 'echo "$out" | grep -qF "pwd=$CWD"' "$out"
  check "record is forgotten after the resumed agent exits" '[ ! -e "$F1" ]'
  printf '#!/bin/sh\nexit 1\n' > "$T/fakebin/codex"
  jq -cn --arg b "$B1" --arg c "$CWD" '{block_id:$b, agent:"codex", chat_id:"failed", cwd:$c, shell_token:"old"}' > "$F1"
  out="$(REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_precmd; true; _rex_agent_restore_precmd" 2>&1)"
  check "zsh: failed resume survives subsequent prompts" 'grep -q failed "$F1" && echo "$out" | grep -q "Saved chat kept"' "$out"

  : > "$T/agent.log"
  jq -cn --arg b $B1 '{block_id:$b, agent:"claude", chat_id:"old-chat", cwd:"/", shell_token:"old-shell"}' > "$F1"
  REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER=$B1 zsh -f -i -c "source '$ZS'; _rex_agent_restore_precmd" >/dev/null 2>&1
  check "a nested shell in the same pane doesn't resume" '[ ! -s "$T/agent.log" ] && [ -e "$F1" ]'

  REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' REX_AGENT_RESTORE_MODE=off zsh -f -i -c "source '$ZS'; _rex_agent_restore_precmd" >/dev/null 2>&1
  check "off mode doesn't resume and keeps the record" '[ ! -s "$T/agent.log" ] && [ -e "$F1" ]'

  # A record written by an agent started from this same shell is removed at
  # the next prompt.
  out="$(REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_first=0; jq -cn --arg t \"\$REX_AGENT_RESTORE_SHELL_TOKEN\" '{shell_token:\$t}' > '$F1'; true; _rex_agent_restore_precmd; [[ -e '$F1' ]] && print kept || print removed" 2>&1)"
  check "agent that exited normally is forgotten at the prompt" '[ "$out" = removed ]' "$out"
  out="$(REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_first=0; jq -cn --arg t \"\$REX_AGENT_RESTORE_SHELL_TOKEN\" '{shell_token:\$t}' > '$F1'; (exit 129); _rex_agent_restore_precmd; [[ -e '$F1' ]] && print kept || print removed" 2>&1)"
  check "agent that was hung up on is kept" '[ "$out" = kept ]' "$out"
  for st in 137 143; do
    out="$(REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_first=0; jq -cn --arg t \"\$REX_AGENT_RESTORE_SHELL_TOKEN\" '{shell_token:\$t}' > '$F1'; (exit $st); _rex_agent_restore_precmd; [[ -e '$F1' ]] && print kept || print removed" 2>&1)"
    check "agent killed at logout or restart (exit $st) is kept" '[ "$out" = kept ]' "$out"
  done
  out="$(REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' zsh -f -i -c "source '$ZS'; _rex_agent_restore_first=0; jq -cn --arg t \"\$REX_AGENT_RESTORE_SHELL_TOKEN\" '{shell_token:\$t}' > '$F1'; (exit 130); _rex_agent_restore_precmd; [[ -e '$F1' ]] && print kept || print removed" 2>&1)"
  check "agent quit with Ctrl+C (exit 130) is forgotten" '[ "$out" = removed ]' "$out"
  out="$(REX_BLOCK='' zsh -f -i -c "source '$ZS'; print \${+functions[_rex_agent_restore_precmd]}" 2>&1)"
  check "outside Rex the integration does nothing" '[ "$out" = 0 ]' "$out"
else
  echo "  skip (zsh not found)"
fi

echo "bash integration"
BS="$ROOT/share/rex-agent-restore/rex-agent-restore.bash"
: > "$T/agent.log"
jq -cn --arg b $B1 --arg c "$CWD" '{block_id:$b, agent:"claude", chat_id:"bash-chat", cwd:$c, shell_token:"old-shell"}' > "$F1"
REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' bash --norc -i -c "source '$BS'; _rex_agent_restore_prompt" >/dev/null 2>&1
check "bash: first prompt resumes the saved chat" 'grep -q "fake claude --resume bash-chat" "$T/agent.log"'
check "bash: record forgotten after exit" '[ ! -e "$F1" ]'
jq -cn --arg b "$B1" --arg c "$CWD" '{block_id:$b, agent:"codex", chat_id:"failed", cwd:$c, shell_token:"old"}' > "$F1"
REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' bash --norc -i -c "source '$BS'; _rex_agent_restore_prompt; true; _rex_agent_restore_prompt" >/dev/null 2>&1
check "bash: failed resume survives subsequent prompts" 'grep -q failed "$F1"'

echo "fish integration"
if command -v fish >/dev/null 2>&1; then
  FS="$ROOT/share/rex-agent-restore/rex-agent-restore.fish"
  # Fish types the resume command into the pane through Rex: a fake rex logs it.
  printf '#!/bin/sh\ncase "$*" in *program_resume_records) exit 1 ;; esac\nprintf "%%s|" "$@" >> "%s"\necho >> "%s"\nexit ${FAKE_REX_EXIT:-0}\n' "$T/rex.log" "$T/rex.log" > "$T/fakebin/rex"
  chmod +x "$T/fakebin/rex"
  fish_run() { REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER='' fish --no-config -i -c "source '$FS'; $1" 2>&1; }
  old_record() { jq -cn --arg b $B1 --arg c "$CWD" '{block_id:$b, agent:"claude", chat_id:"fish-chat", cwd:$c, shell_token:"old-shell"}' > "$F1"; }
  kept() { echo "; test -e '$F1'; and echo STATE=kept; or echo STATE=removed"; }

  : > "$T/rex.log"; old_record
  want="$(REX_BLOCK=$B1 "$BIN" resume-command)"
  out="$(fish_run "emit fish_prompt")"
  check "fish: first prompt types the resume command into the pane" 'grep -qF "send|-b|$B1|--|$want" "$T/rex.log"' "$out$(cat "$T/rex.log")"
  out="$(cd / && fish --no-config -c "$want; and pwd" 2>&1)"
  check "fish: runs the resume command in the saved folder, quotes and all" '[ "$out" = "$CWD" ]' "$out"
  out="$(fish_run "emit fish_prompt; true; emit fish_postexec$(kept)")"
  check "fish: record is forgotten after the resumed agent exits" 'echo "$out" | grep -q STATE=removed' "$out"
  old_record
  out="$(fish_run "emit fish_prompt; sh -c 'exit 143'; emit fish_postexec$(kept)")"
  check "fish: record is kept when the resumed agent is killed" 'echo "$out" | grep -q STATE=kept' "$out"
  out="$(fish_run "emit fish_prompt; false; emit fish_postexec; emit fish_prompt$(kept)")"
  check "fish: failed resume survives subsequent prompts" 'echo "$out" | grep -q STATE=kept' "$out"
  old_record
  out="$(fish_run "emit fish_prompt; emit fish_prompt$(kept)")"
  check "fish: an empty Enter before the resume command runs keeps the record" 'echo "$out" | grep -q STATE=kept' "$out"
  : > "$T/rex.log"
  out="$(fish_run "emit fish_prompt; emit fish_prompt")"
  check "fish: only the first prompt resumes" '[ "$(grep -c send "$T/rex.log")" = 1 ]' "$(cat "$T/rex.log")"

  : > "$T/rex.log"
  REX_BLOCK=$B1 _REX_AGENT_RESTORE_OWNER=$B1 fish --no-config -i -c "source '$FS'; emit fish_prompt" >/dev/null 2>&1
  check "fish: a nested shell in the same pane doesn't resume" '[ ! -s "$T/rex.log" ] && [ -e "$F1" ]'
  REX_AGENT_RESTORE_MODE=off fish_run "emit fish_prompt" >/dev/null
  check "fish: off mode doesn't resume and keeps the record" '[ ! -s "$T/rex.log" ] && [ -e "$F1" ]'
  out="$(REX_AGENT_RESTORE_MODE=prompt fish_run "emit fish_prompt")"
  check "fish: prompt mode asks instead of resuming" '[ ! -s "$T/rex.log" ] && echo "$out" | grep -q "press Enter"' "$out"
  out="$(FAKE_REX_EXIT=1 fish_run "emit fish_prompt; true; emit fish_postexec$(kept)")"
  check "fish: if Rex can't be reached, it asks and keeps the record" 'echo "$out" | grep -q "couldn.t reach Rex" && echo "$out" | grep -q STATE=kept' "$out"

  # A record written by an agent started from this same shell.
  own="set -g _rex_agent_restore_first 0; jq -cn --arg t \$REX_AGENT_RESTORE_SHELL_TOKEN '{shell_token:\$t}' > '$F1'"
  out="$(fish_run "$own; true; emit fish_postexec; emit fish_prompt$(kept)")"
  check "fish: agent that exited normally is forgotten at the prompt" 'echo "$out" | grep -q STATE=removed' "$out"
  for st in 129 137 143; do
    out="$(fish_run "$own; sh -c 'exit $st'; emit fish_postexec; emit fish_prompt$(kept)")"
    check "fish: agent killed with exit $st is kept" 'echo "$out" | grep -q STATE=kept' "$out"
  done
  out="$(fish_run "echo \$REX_AGENT_RESTORE_SHELL_TOKEN")"
  check "fish: shell token has a random part" 'echo "$out" | grep -Eq "^[0-9]+-[0-9]+-[0-9]+$"' "$out"
  out="$(REX_BLOCK='' fish --no-config -i -c "source '$FS'; functions -q _rex_agent_restore_prompt; and echo defined; or echo none" 2>&1)"
  check "fish: outside Rex the integration does nothing" '[ "$out" = none ]' "$out"
  rm -f "$F1" "$T/fakebin/rex"
else
  echo "  skip (fish not found)"
fi

echo
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
