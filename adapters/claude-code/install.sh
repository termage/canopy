# shellcheck shell=sh
# shellcheck disable=SC2154  # CANOPY_ADAPTER_DIR and CANOPY_TX are exported by bin/canopy-agent before it sources this file
# Puts canopy's hooks into Claude Code's own settings file.
#
# Sourced by bin/canopy-agent inside a transaction, so canopy_die,
# canopy_have and canopy_agent_own are already defined, and $CANOPY_TX and
# $CANOPY_ADAPTER_DIR are already set. Every file this touches goes through
# canopy_agent_own first; that is what makes `canopy restore` able to put
# the user's settings back byte for byte. Sourced from an `if`, so errexit is
# off here: every failure is caught by hand.
#
# settings.json holds the hooks of one installer, never two, or every event
# is reported twice. Installing here drops grofe's entries (`grofe agent setup
# claude` writes `agent report ... --hook claude`) before adding canopy's.
# When canopy-agent has handed the setup to grofe, and grofe has succeeded, it
# sets CANOPY_AGENT_HANDOFF, and this drops canopy's entries instead and adds
# none. settings.jq is the only code that reads or writes the file.

claude_config_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
claude_settings="$claude_config_dir/settings.json"
claude_report="$CANOPY_ADAPTER_DIR/report.sh"
claude_new="$claude_settings.canopy-merge.$$"

# claude_settings_jq <op>
# Prints settings.jq's <op> over settings.json; a missing or 0-byte file reads
# as {}. Fails on anything that is not one JSON value, and on no output.
claude_settings_jq() {
  {
    if [ -s "$claude_settings" ]; then cat "$claude_settings"; else printf '{}'; fi
  } | jq -e -s -r --arg op "$1" --arg report "$claude_report" \
    --slurpfile hooks "$CANOPY_ADAPTER_DIR/hooks.json" \
    -f "$CANOPY_ADAPTER_DIR/settings.jq"
}

claude_refuse() {
  rm -f "$claude_new"
  canopy_die "canopy-agent: $claude_settings is not valid JSON, so canopy will not rewrite it"
}

claude_need_jq() {
  canopy_have jq ||
    canopy_die "canopy-agent: editing $claude_settings needs jq, which is not installed; install jq, or edit its \"hooks\" key by hand (canopy's hooks are $CANOPY_ADAPTER_DIR/hooks.json with {report} replaced by $claude_report; grofe's run \`agent report ... --hook claude\`)"
}

if [ -n "${CANOPY_AGENT_HANDOFF:-}" ]; then
  claude_op=handoff
  # A missing or empty file holds nothing of canopy's, so there is nothing to
  # drop, no jq to need, and no transaction.
  [ -s "$claude_settings" ] || exit 0
  claude_need_jq
  claude_owned="$(claude_settings_jq owned)" || claude_refuse
  [ "$claude_owned" != no ] || exit 0
else
  claude_op=install
  claude_need_jq
  # The directory is required to exist rather than created. If Claude Code
  # has never run for this user there is nothing to hook into, and canopy
  # inventing a configuration directory for an agent that is not installed
  # is a surprise, not a convenience.
  [ -d "$claude_config_dir" ] ||
    canopy_die "canopy-agent: $claude_config_dir does not exist, so Claude Code is not set up for this user; nothing to install into"
fi

# canopy-agent runs the checks above before it hands off to grofe.
[ -z "${CANOPY_AGENT_PREFLIGHT:-}" ] || exit 0

canopy_agent_own "$claude_settings"

# Never an empty file: a settings.json Claude Code cannot parse stops it from
# starting at all.
if ! claude_settings_jq "$claude_op" >"$claude_new" || [ ! -s "$claude_new" ]; then
  claude_refuse
fi
# Renamed over the path rather than written into it. When settings.json is a
# symlink, which a dotfiles manager routinely makes it, writing into it would
# modify a file canopy never recorded and cannot promise to restore.
mv "$claude_new" "$claude_settings"
