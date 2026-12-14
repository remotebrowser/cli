#!/usr/bin/env bash
# Tests the part of install.sh that adds the skill to the tools of the user. It sources install.sh,
# so main does not run, and uses an empty home directory for each case.
#
# Usage: tests/install_skill.sh

set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../install.sh
source "$DIR/../install.sh"
unset CLAUDE_CONFIG_DIR CODEX_HOME GROK_HOME HERMES_HOME XDG_CONFIG_HOME

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

printf -- '---\nname: remote-browser\ndescription: test\n---\nnew\n' >"$WORK/SKILL.md"
printf '<!doctype html>\n<html>not found</html>\n' >"$WORK/page.html"
printf -- '---\nname: other\n---\n' >"$WORK/other.md"
REMOTEBROWSER_SKILL_URL=file://$WORK/SKILL.md

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Runs install_skill with a new empty HOME. Sets OUT, ERR and STATUS.
run() {
  STATUS=0
  install_skill >"$WORK/out" 2>"$WORK/err" || STATUS=$?
  OUT=$(cat "$WORK/out")
  ERR=$(cat "$WORK/err")
}

new_home() {
  HOME=$(mktemp -d "$WORK/home.XXXXXX")
}

# The number of SKILL.md files under HOME.
count() {
  find "$HOME" -name SKILL.md | wc -l | tr -d ' '
}

expect_out() {
  [[ $OUT == "$1" ]] || fail "$2: expected output:
$1
got:
$OUT"
}

# Only the tools whose directory exists.
new_home
mkdir -p "$HOME/.claude" "$HOME/.codex" "$HOME/.config/opencode" "$HOME/.pi" "$HOME/.gemini"
run
[[ $STATUS == 0 && -z $ERR ]] || fail "tools: status $STATUS, $ERR"
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Claude Code: ~/.claude/skills/remote-browser
Added the skill for Codex: ~/.codex/skills/remote-browser
Added the skill for OpenCode: ~/.config/opencode/skills/remote-browser
Added the skill for Pi: ~/.pi/agent/skills/remote-browser" "tools"
cmp -s "$WORK/SKILL.md" "$HOME/.claude/skills/remote-browser/SKILL.md" || fail "tools: wrong SKILL.md"
[[ $(count) == 4 ]] || fail "tools: expected 4 files, got $(count)"
[[ ! -e $HOME/.gemini/config ]] || fail "tools: ~/.gemini alone added the skill"
[[ ! -e $HOME/.cline/skills ]] || fail "tools: created ~/.cline"
echo "ok - adds the skill only for the tools that are installed"

# Antigravity: one skill, even when every directory of it exists.
new_home
mkdir -p "$HOME/.gemini/antigravity" "$HOME/.gemini/antigravity-ide" "$HOME/.gemini/antigravity-cli" \
  "$HOME/.gemini/config"
run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Antigravity: ~/.gemini/config/skills/remote-browser" "antigravity"
[[ $(count) == 1 ]] || fail "antigravity: expected 1 file, got $(count)"
echo "ok - Antigravity gets the skill once"

# Absolute CODEX_HOME and XDG_CONFIG_HOME are followed, relative ones are not.
new_home
mkdir -p "$HOME/codex" "$HOME/xdg/opencode" "$HOME/.codex" "$HOME/.config/opencode"
CODEX_HOME=$HOME/codex XDG_CONFIG_HOME=$HOME/xdg run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Codex: ~/codex/skills/remote-browser
Added the skill for OpenCode: ~/xdg/opencode/skills/remote-browser" "absolute"
[[ $(count) == 2 ]] || fail "absolute: expected 2 files, got $(count)"
new_home
mkdir -p "$HOME/.codex" "$HOME/.config/opencode" "$HOME/codex" "$HOME/xdg/opencode"
cd "$HOME"
CODEX_HOME=codex XDG_CONFIG_HOME=xdg run
cd "$DIR"
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Codex: ~/.codex/skills/remote-browser
Added the skill for OpenCode: ~/.config/opencode/skills/remote-browser" "relative"
echo "ok - follows absolute CODEX_HOME and XDG_CONFIG_HOME, ignores relative ones"

# A page that is not a skill, another skill, and a URL that does not work: nothing is written, and
# it only warns.
for url in "file://$WORK/page.html" "file://$WORK/other.md" "file://$WORK/missing.md"; do
  new_home
  mkdir -p "$HOME/.claude"
  REMOTEBROWSER_SKILL_URL=$url run
  [[ $STATUS == 0 ]] || fail "$url: status $STATUS"
  [[ $OUT == "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):" ]] || fail "$url: printed $OUT"
  [[ $ERR == *"install.sh: warning: "* ]] || fail "$url: no warning"
  [[ $(count) == 0 ]] || fail "$url: wrote a SKILL.md"
done
echo "ok - a bad download only warns and writes nothing"

# Running the script again replaces the skill.
new_home
mkdir -p "$HOME/.claude/skills/remote-browser"
echo old >"$HOME/.claude/skills/remote-browser/SKILL.md"
run
cmp -s "$WORK/SKILL.md" "$HOME/.claude/skills/remote-browser/SKILL.md" || fail "rerun: old SKILL.md kept"
[[ -z $(find "$HOME" -name '.SKILL.md.tmp') ]] || fail "rerun: left a temporary file"
echo "ok - a new run updates the skill"

# ~/.agents/skills exists: Codex and OpenCode share one copy there, Claude Code gets its own.
new_home
mkdir -p "$HOME/.agents/skills" "$HOME/.claude" "$HOME/.codex" "$HOME/.config/opencode"
run
[[ $STATUS == 0 && -z $ERR ]] || fail "shared: status $STATUS, $ERR"
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Claude Code: ~/.claude/skills/remote-browser
Found ~/.agents/skills, so Codex and OpenCode share one copy: ~/.agents/skills/remote-browser" "shared"
cmp -s "$WORK/SKILL.md" "$HOME/.agents/skills/remote-browser/SKILL.md" || fail "shared: wrong SKILL.md"
[[ ! -e $HOME/.codex/skills && ! -e $HOME/.config/opencode/skills ]] || fail "shared: wrote a copy for a tool"
[[ $(count) == 2 ]] || fail "shared: expected 2 files, got $(count)"
echo "ok - tools that read ~/.agents/skills share one copy"

# The line names only the tools that are installed.
new_home
mkdir -p "$HOME/.agents/skills" "$HOME/.pi"
run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Found ~/.agents/skills, so Pi shares one copy: ~/.agents/skills/remote-browser" "shared one"
mkdir -p "$HOME/.codex" "$HOME/.config/opencode"
run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Found ~/.agents/skills, so Codex, OpenCode and Pi share one copy: ~/.agents/skills/remote-browser" "shared three"
[[ $(count) == 1 ]] || fail "shared three: expected 1 file, got $(count)"
echo "ok - names only the tools that are installed"

# ~/.agents/skills exists and no tool is installed: the user chose it, so write it, and no hint.
new_home
mkdir -p "$HOME/.agents/skills"
run
[[ $STATUS == 0 && -z $ERR ]] || fail "shared only: status $STATUS, $ERR"
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill to ~/.agents/skills/remote-browser" "shared only"
[[ $(count) == 1 ]] || fail "shared only: expected 1 file, got $(count)"
echo "ok - writes ~/.agents/skills even with no tool"

# ~/.agents without skills/ is not the shared directory: Codex gets its own copy, ~/.agents stays empty.
new_home
mkdir -p "$HOME/.agents" "$HOME/.codex"
run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Codex: ~/.codex/skills/remote-browser" "agents only"
[[ -z $(ls -A "$HOME/.agents") ]] || fail "agents only: wrote into ~/.agents"
echo "ok - ~/.agents alone is not used"

# No shared directory: Codex falls back to its own directory.
new_home
mkdir -p "$HOME/.codex"
run
expect_out "Adding the skill (set REMOTEBROWSER_SKIP_SKILL=1 to skip):
Added the skill for Codex: ~/.codex/skills/remote-browser" "no shared"
[[ ! -e $HOME/.agents ]] || fail "no shared: created ~/.agents"
cmp -s "$WORK/SKILL.md" "$HOME/.codex/skills/remote-browser/SKILL.md" || fail "no shared: wrong SKILL.md"
echo "ok - without ~/.agents/skills, Codex gets its own copy"

# No tool: no download, only a hint. The URL does not work, so a download would warn.
new_home
REMOTEBROWSER_SKILL_URL=file://$WORK/missing.md run
[[ $STATUS == 0 && -z $ERR ]] || fail "no tool: status $STATUS, err $ERR"
expect_out "To use the skill, install Claude Code, Codex or another tool, then run this script again." "no tool"
[[ -z $(ls -A "$HOME") ]] || fail "no tool: created files"
echo "ok - no tool means no download, only a hint"
