#!/bin/sh
# Tests for bin/mlisb with a fake `open`; only temp files are touched.
here=$(cd "$(dirname "$0")" && pwd)
mlisb=$here/mlisb
T=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/mlisb-test-XXXXXX")" && pwd)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
cat > "$T/bin/open" <<'EOF'
#!/bin/sh
{ echo "open"; for a in "$@"; do echo "  $a"; done; } >> "$OPEN_LOG"
EOF
chmod +x "$T/bin/open"
PATH=$T/bin:$PATH
OPEN_LOG=$T/log
export PATH OPEN_LOG
unset MLISB_BUNDLE_ID CLAUDE_CONFIG_DIR COPILOT_HOME CODEX_HOME
B=net.favoretti.mlisb

fails=0
check() { # name expected-log
  want=$(printf '%s' "$2")
  got=$(cat "$OPEN_LOG" 2>/dev/null)
  if [ "$got" = "$want" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "--- want"; echo "$want"; echo "--- got"; echo "$got"; fails=$((fails + 1)); fi
}
assert() { # name command...
  name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}
fresh() { : > "$OPEN_LOG"; }
count() { grep -c -- "$1" "$2" || true; }

cd "$T" || exit 1
mkdir -p dir
printf 'a\nb\nc\n' > notes.md
printf 'x\n' > 'odd:7.md'

fresh; sh "$mlisb" notes.md dir
check "plain open" "open
  -b
  $B
  notes.md
  dir"

fresh; sh "$mlisb" notes.md:2
check "file:line" "open
  -b
  $B
  $T/notes.md
open
  -b
  $B
  mlisb://line?file=$(printf %s "$T/notes.md" | od -An -v -tx1 | tr -d ' \n' | sed 's/../%&/g')&line=2"

fresh; sh "$mlisb" --line 3 notes.md
assert "--line sends a line request" grep -q "&line=3\$" "$OPEN_LOG"
assert "--line opens the file first" sh -c "sed -n 4p '$OPEN_LOG' | grep -q 'notes.md'"

fresh; sh "$mlisb" 'odd:7.md'
check "existing file with a colon opens as is" "open
  -b
  $B
  odd:7.md"

fresh; sh "$mlisb" fresh.md:5
assert "missing markdown file is created" test -f fresh.md
assert "missing file with :N still gets the line" grep -q "&line=5\$" "$OPEN_LOG"

for ext in mkd mdx qmd rmd mdc; do
  fresh; sh "$mlisb" "extra.$ext"
  assert "creates missing .$ext file" test -f "extra.$ext"
  fresh; : > "$T/n.$ext"; printf '{"tool_input":{"file_path":"%s/n.%s"}}' "$T" "$ext" | sh "$mlisb" notify
  assert "notify accepts .$ext" grep -q "n.$ext" "$OPEN_LOG"
done

fresh; sh "$mlisb" made.md
assert "creates missing markdown file" test -f made.md
check "created file is opened" "open
  -b
  $B
  made.md"

fresh; printf 'hello\n' | sh "$mlisb" - >/dev/null
tmp=$(sed -n 4p "$OPEN_LOG" | sed 's/^  //')
assert "stdin opens a temp .md" test "${tmp%.md}" != "$tmp"
assert "stdin content is in the file" grep -q hello "$tmp"
rm -f "$tmp"

fresh; MLISB_BUNDLE_ID=x.y sh "$mlisb" notes.md
assert "MLISB_BUNDLE_ID is honoured" grep -qx '  x.y' "$OPEN_LOG"

# --- notify
md=$T/note.md; : > "$md"
for key in '"tool_input":{"file_path":"%s"}' '"tool_input":{"path":"%s"}' '"tool_response":{"filePath":"%s"}'; do
  fresh
  # shellcheck disable=SC2059
  json="{$(printf "$key" "$md")}"
  out=$(printf '%s' "$json" | sh "$mlisb" notify 2>&1); st=$?
  check "notify $(echo "$key" | cut -d'"' -f2,4)" "open
  -g
  -b
  $B
  $md"
  assert "notify is silent and exits 0" test -z "$out" -a $st -eq 0
done

fresh; out=$(echo 'not json {' | sh "$mlisb" notify 2>&1); st=$?
check "notify with garbage opens nothing" ""
assert "notify with garbage is silent, exit 0" test -z "$out" -a $st -eq 0

: > "$T/a.txt"
fresh; out=$(printf '{"tool_input":{"file_path":"%s/a.txt"}}' "$T" | sh "$mlisb" notify 2>&1); st=$?
check "notify ignores non-markdown" ""
assert "notify non-markdown exit 0" test -z "$out" -a $st -eq 0

fresh; printf '{"tool_input":{"file_path":"%s/missing.md"}}' "$T" | sh "$mlisb" notify
check "notify ignores a missing file" ""

fresh; printf '{"tool_input":{"command":"ls"}}' | sh "$mlisb" notify; st=$?
check "notify with no path opens nothing" ""
assert "notify with no path exit 0" test $st -eq 0

fresh; : > "$T/up.MD"; printf '{"tool_input":{"file_path":"%s/up.MD"}}' "$T" | sh "$mlisb" notify
assert "notify accepts an upper-case extension" grep -q 'up.MD' "$OPEN_LOG"


# --- hook
S=$T/s/settings.json
cmd="$mlisb notify"
hook() { sh "$mlisb" hook "$@" --settings "$S"; }

out=$(hook install); st=$?
assert "install creates a missing file" test -f "$S" -a $st -eq 0
assert "install output names the path" sh -c "echo '$out' | grep -qF '$S'"
assert "created file is valid JSON" plutil -convert json -o /dev/null "$S"
assert "created file has the matcher" grep -q 'Write|Edit|MultiEdit' "$S"
assert "created file has the command" grep -qF "\"$cmd\"" "$S"
assert "no backup for a new file" test ! -e "$S.mlisb-backup"

hook install >/dev/null
assert "install twice does not duplicate" test "$(count "$cmd" "$S")" = 1
assert "install twice leaves a backup" test -f "$S.mlisb-backup"

cat > "$S" <<'EOF'
{"theme":"dark","permissions":{"allow":["Bash(ls)"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo done"}]}],"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/x/other"}]}]}}
EOF
cp "$S" "$T/orig"
hook install >/dev/null
assert "install keeps other settings" sh -c "grep -q '\"theme\": \"dark\"' '$S' && grep -q 'Bash(ls)' '$S' && grep -q 'echo done' '$S' && grep -q '/x/other' '$S'"
assert "backup equals the previous file" cmp -s "$T/orig" "$S.mlisb-backup"
assert "installed alongside" grep -qF "\"$cmd\"" "$S"
hook uninstall >/dev/null
assert "uninstall removes only ours" sh -c "! grep -qF '$cmd' '$S' && grep -q '/x/other' '$S' && grep -q 'echo done' '$S' && grep -q 'dark' '$S'"
assert "uninstall result is valid JSON" plutil -convert json -o /dev/null "$S"
out=$(hook uninstall); st=$?
assert "uninstall when absent is a no-op, exit 0" test $st -eq 0

printf '{"hooks":{"PostToolUse":[{"matcher":"Write","hooks":[{"type":"command","command":"/x/other"},{"type":"command","command":"%s"}]}]}}' "$cmd" > "$S"
hook uninstall >/dev/null
assert "uninstall keeps a sibling hook in the same entry" sh -c "grep -q '/x/other' '$S' && ! grep -qF '$cmd' '$S'"

printf '{ broken' > "$S"; cp "$S" "$T/orig"
out=$(hook install 2>&1); st=$?
assert "invalid JSON is refused" test $st -ne 0
assert "refusal message is clear" sh -c "echo '$out' | grep -q 'not valid JSON'"
assert "invalid file untouched" cmp -s "$T/orig" "$S"
rm -f "$S.mlisb-backup"
hook uninstall >/dev/null 2>&1; st=$?
assert "uninstall of invalid JSON refused, untouched" sh -c "test $st -ne 0 && cmp -s '$T/orig' '$S'"

S2=$T/never/settings.json
out=$(sh "$mlisb" hook uninstall --settings "$S2"); st=$?
assert "uninstall with no file is a no-op" test $st -eq 0 -a ! -e "$S2"

# --- notify: other agents' payloads
mkdir -p "$T/w/docs"; : > "$T/w/docs/a.md"; : > "$T/w/docs/b.md"; : > "$T/w/x.txt"
fresh; out=$(printf '{"toolCall":{"name":"write_file","args":{"Path":"docs/a.md"}},"cwd":"%s/w"}' "$T" | sh "$mlisb" notify --json); st=$?
check "notify antigravity relative Path against cwd" "open
  -g
  -b
  $B
  $T/w/docs/a.md"
assert "notify --json prints {} and exits 0" test "$out" = '{}' -a $st -eq 0
fresh; printf '{"toolCall":{"args":{"TargetFile":"%s/w/docs/b.md"}}}' "$T" | sh "$mlisb" notify
assert "notify antigravity TargetFile" grep -q "docs/b.md" "$OPEN_LOG"
fresh; printf '{"toolName":"create","toolArgs":{"path":"%s/w/docs/a.md"}}' "$T" | sh "$mlisb" notify
assert "notify copilot toolArgs object" grep -q "docs/a.md" "$OPEN_LOG"
fresh; printf '{"toolName":"edit","toolArgs":"{\\"path\\":\\"%s/w/docs/b.md\\"}"}' "$T" | sh "$mlisb" notify
assert "notify copilot toolArgs as a JSON string" grep -q "docs/b.md" "$OPEN_LOG"
fresh; printf '{"tool_name":"apply_patch","cwd":"%s/w","tool_input":{"command":"*** Begin Patch\\n*** Update File: docs/a.md\\n@@\\n-x\\n+y\\n*** Add File: docs/b.md\\n+z\\n*** Update File: x.txt\\n*** Delete File: docs/gone.md\\n*** End Patch"}}' "$T" | sh "$mlisb" notify
check "notify codex patch opens each markdown file once" "open
  -g
  -b
  $B
  $T/w/docs/a.md
open
  -g
  -b
  $B
  $T/w/docs/b.md"
fresh; printf '{"tool_name":"apply_patch","cwd":"%s/w","tool_input":"*** Begin Patch\\n*** Update File: docs/a.md\\n*** End Patch"}' "$T" | sh "$mlisb" notify
assert "notify codex patch as a plain string" grep -q "docs/a.md" "$OPEN_LOG"
fresh; printf '{"tool_input":{"file_path":"%s/w/docs/a.md"},"tool_response":{"filePath":"%s/w/docs/a.md"}}' "$T" "$T" | sh "$mlisb" notify
assert "notify opens a file named twice only once" test "$(count docs/a.md "$OPEN_LOG")" = 1
fresh; out=$(echo 'garbage' | sh "$mlisb" notify --json); st=$?
assert "notify --json with garbage still prints {}" test "$out" = '{}' -a $st -eq 0

# --- hook: other agents
G=$T/g/settings.json; mkdir -p "$T/g"
printf '{"security":{"auth":"x"},"hooks":{"AfterTool":[{"matcher":"x","hooks":[{"type":"command","command":"/x/other"}]}]}}' > "$G"
sh "$mlisb" hook install gemini --settings "$G" >/dev/null
assert "gemini: AfterTool with its matcher" sh -c "plutil -extract hooks.AfterTool.1.matcher raw -o - '$G' | grep -qx 'write_file|replace'"
assert "gemini: command asks for a JSON reply" sh -c "plutil -extract hooks.AfterTool.1.hooks.0.command raw -o - '$G' | grep -q 'notify --json\$'"
assert "gemini: keeps other settings" sh -c "grep -q '/x/other' '$G' && grep -q auth '$G'"
sh "$mlisb" hook install gemini --settings "$G" >/dev/null
assert "gemini: install twice does not duplicate" test "$(count 'notify --json' "$G")" = 1
sh "$mlisb" hook uninstall gemini --settings "$G" >/dev/null
assert "gemini: uninstall removes only ours" sh -c "! grep -q 'mlisb notify' '$G' && grep -q '/x/other' '$G'"

C=$T/c/hooks.json
out=$(sh "$mlisb" hook install codex --settings "$C")
assert "codex: PostToolUse on apply_patch" sh -c "plutil -extract hooks.PostToolUse.0.matcher raw -o - '$C' | grep -q apply_patch"
assert "codex: install says to approve in /hooks" sh -c "echo '$out' | grep -q '/hooks'"
sh "$mlisb" hook uninstall codex --settings "$C" >/dev/null
assert "codex: uninstall leaves valid JSON without ours" sh -c "plutil -convert json -o /dev/null '$C' && ! grep -q 'mlisb notify' '$C'"

P=$T/p/hooks/mlisb.json
sh "$mlisb" hook install copilot --settings "$P" >/dev/null
assert "copilot: own file with version 1" sh -c "plutil -extract version raw -o - '$P' | grep -qx 1"
assert "copilot: flat entry with bash command" sh -c "plutil -extract hooks.PostToolUse.0.bash raw -o - '$P' | grep -q 'mlisb notify\$'"
sh "$mlisb" hook uninstall copilot --settings "$P" >/dev/null
assert "copilot: uninstall deletes the file it owned" test ! -e "$P"

A=$T/a/hooks.json; mkdir -p "$T/a"
printf '{"guard":{"enabled":true,"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"/x/guard"}]}]}}' > "$A"
sh "$mlisb" hook install antigravity --settings "$A" >/dev/null
assert "antigravity: own named group on PostToolUse" sh -c "plutil -extract mlisb.PostToolUse.0.matcher raw -o - '$A' | grep -q edit_file"
assert "antigravity: keeps other groups" grep -q '/x/guard' "$A"
sh "$mlisb" hook uninstall antigravity --settings "$A" >/dev/null
assert "antigravity: uninstall removes the group only" sh -c "! grep -q mlisb '$A' && grep -q '/x/guard' '$A'"

H=$T/home; mkdir -p "$H/.claude" "$H/.codex"
out=$(HOME=$H sh "$mlisb" hook install); st=$?
assert "install with no agent covers the ones present" sh -c "test $st -eq 0 && test -f '$H/.claude/settings.json' && test -f '$H/.codex/hooks.json'"
assert "install with no agent skips the absent ones" sh -c "test ! -e '$H/.gemini' && test ! -e '$H/.copilot'"
out=$(HOME=$H sh "$mlisb" hook uninstall); st=$?
assert "uninstall with no agent removes from each" sh -c "test $st -eq 0 && ! grep -q 'mlisb notify' '$H/.claude/settings.json' '$H/.codex/hooks.json'"
out=$(HOME=$T/empty sh "$mlisb" hook install 2>&1); st=$?
assert "install with no agent found fails clearly" sh -c "test $st -eq 1 && echo '$out' | grep -q 'found none'"
sh "$mlisb" hook install claude codex --settings "$S" 2>/dev/null; st=$?
assert "--settings with two agents is refused" test $st -eq 2
sh "$mlisb" hook install vim 2>/dev/null; st=$?
assert "unknown agent is refused" test $st -eq 2

fresh; sh "$mlisb" --bogus 2>"$T/err"; st=$?
assert "unknown option exits 2" test $st -eq 2
assert "unknown option prints help to stderr" grep -q usage "$T/err"
assert "unknown option opens nothing" test ! -s "$OPEN_LOG"
assert "--help succeeds" sh -c "sh '$mlisb' --help | grep -q 'hook install'"

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
