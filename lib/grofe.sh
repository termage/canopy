# shellcheck shell=sh

# The one place canopy finds grofe, and asks what it is running under.
# $CANOPY_GROFE names a grofe binary (a path, or a name on PATH); without it
# the binary is `grofe` on PATH. Setting it makes it the only candidate: an
# override that quietly fell back to something else would be no override.

# canopy_grofe_exe <name-or-path>
# The one lookup: prints <name-or-path>, found through PATH and resolved
# through any symlink, when that is an executable regular file, and returns 1
# otherwise. `command -v` alone is not enough: dash's accepts a file it could
# not run, and a directory is not a binary either.
canopy_grofe_exe() {
  canopy_grofe_path="$(command -v "$1")" || return 1
  canopy_grofe_real="$(readlink -f "$canopy_grofe_path" 2>/dev/null)" || canopy_grofe_real="$canopy_grofe_path"
  [ -f "$canopy_grofe_real" ] && [ -x "$canopy_grofe_real" ] || return 1
  printf '%s' "$canopy_grofe_real"
}

# canopy_grofe_named <name-or-path>
# canopy_grofe_exe, taken only when the file it resolves to is named grofe:
# that is how grofe answering to the tmux name (a symlink to it) is told from
# real tmux.
canopy_grofe_named() {
  canopy_grofe_real="$(canopy_grofe_exe "$1")" || return 1
  [ "${canopy_grofe_real##*/}" = grofe ] || return 1
  printf '%s' "$canopy_grofe_real"
}

# canopy_grofe_installed
# Prints grofe's path when a grofe can be found that way, and returns 1
# otherwise. Cheap, so it is what a hook runs.
canopy_grofe_installed() {
  canopy_grofe_exe "${CANOPY_GROFE:-grofe}"
}

# canopy_grofe_pane_binary
# canopy_grofe_installed, but only inside a grofe pane ($GROFE is set in every
# grofe pane and shell). Returns 1 otherwise, and the tmux path is the one to
# take.
canopy_grofe_pane_binary() {
  [ -n "${GROFE:-}" ] || return 1
  canopy_grofe_installed
}

# canopy_on_grofe
# True when this runs in a grofe pane ($GROFE) or the running server is grofe
# (needs lib/tmux.sh). The test for "grofe does this itself": persistence and
# adopt, which only mean something on the server in use.
canopy_on_grofe() {
  [ -n "${GROFE:-}" ] || canopy_tmux_grofe_version >/dev/null
}

# canopy_grofe_binary
# Prints the path of a grofe binary to run grofe's own verbs with, or
# returns 1 when there is none (needs lib/tmux.sh).
#
# Needed because grofe's own verbs, `reboot-check` among them, exist only
# under the name grofe: under the tmux name grofe is tmux's CLI, and tmux
# has no such command. So the `tmux` canopy calls everywhere else cannot
# be used, and the binary has to be reached by its real name.
#
# Without $CANOPY_GROFE, the running server's own executable, resolved
# through any symlink, because the server is the authority on which grofe it
# is; taken only when its name is grofe, since on macOS the process table can
# report the `tmux` symlink the server was started through. Then
# canopy_grofe_installed.
canopy_grofe_binary() {
  # shellcheck disable=SC2310  # questions, so a non-zero return is the answer and not a failure to abort on
  if [ -z "${CANOPY_GROFE:-}" ] &&
    canopy_grofe_candidate="$(canopy_tmux_server_binary)" &&
    canopy_grofe_named "$canopy_grofe_candidate"; then
    return 0
  fi
  canopy_grofe_installed
}

# canopy_grofe_hooks_binary
# Prints grofe's path when grofe is the one to set up an agent's hooks, and
# returns 1 when canopy installs its own (needs lib/tmux.sh). The multiplexer
# the caller is in decides, so Claude's settings.json never holds both:
#   in a grofe pane or on a grofe server   grofe
#   in real tmux                           canopy, whatever else is installed
#   in neither                             grofe when $CANOPY_GROFE is set or
#                                          `tmux` on PATH is grofe; else canopy
# Returns 2, saying why on stderr, when grofe is the one but its binary cannot
# be run: canopy's hooks there would be the wrong installer's, and dropping
# canopy's for a grofe that cannot run would leave neither.
canopy_grofe_hooks_binary() {
  # shellcheck disable=SC2310  # questions, so a non-zero return is the answer and not a failure to abort on
  if canopy_on_grofe; then
    canopy_grofe_binary && return 0
  elif [ -n "${TMUX:-}" ]; then
    return 1
  elif [ -n "${CANOPY_GROFE:-}" ]; then
    canopy_grofe_installed && return 0
  else
    canopy_grofe_named tmux
    return
  fi
  if [ -n "${CANOPY_GROFE:-}" ]; then
    printf 'canopy: CANOPY_GROFE=%s is not an executable file\n' "$CANOPY_GROFE" >&2
  else
    printf 'canopy: grofe detected but its binary was not found; set CANOPY_GROFE\n' >&2
  fi
  return 2
}

# canopy_grofe_validate <dir> [<file>...]
# Loads every fragment in <dir>, in the order grofe reads conf.d, then each
# <file> after them (a user.toml, say), with `grofe show-config --file`, and
# fails if grofe reports any error or skips any file. Prints grofe's own
# errors to stderr.
#
# This is the grofe replacement for canopy_tmux_validate. There is no server
# to start and nothing to kill: show-config resolves the config on its own
# and exits, with an exit status that means what it says, which is exactly
# what the throwaway tmux server (sleep 600, a socket, a grep for "invalid")
# was approximating.
#
# XDG_CONFIG_HOME points at an empty directory for the run, so the tree is
# checked on its own, not merged with whatever this machine has in
# ~/.config/grofe. A skipped file counts as a failure: a fragment grofe
# refused for its `requires` header is a fragment that did not load.
#
# $CANOPY_GROFE names the grofe binary; the default is grofe on PATH.
canopy_grofe_validate() {
  canopy_grofe_dir="$1"
  shift
  # shellcheck disable=SC2310  # a question, so a non-zero return is the answer and not a failure to abort on
  if ! canopy_grofe_bin="$(canopy_grofe_installed)"; then
    printf 'canopy_grofe_validate: %s not found on PATH\n' "${CANOPY_GROFE:-grofe}" >&2
    return 1
  fi
  if [ ! -d "$canopy_grofe_dir" ]; then
    printf 'canopy_grofe_validate: no such directory: %s\n' "$canopy_grofe_dir" >&2
    return 1
  fi

  # The extra files come first in "$@"; each fragment is appended, then
  # the extras are rotated round to the end, so they load last.
  canopy_grofe_extras=$#
  canopy_grofe_found=0
  for canopy_grofe_f in "$canopy_grofe_dir"/*.toml; do
    [ -f "$canopy_grofe_f" ] || continue
    set -- "$@" --file "$canopy_grofe_f"
    canopy_grofe_found=1
  done
  if [ "$canopy_grofe_found" -eq 0 ]; then
    printf 'canopy_grofe_validate: no fragments in %s\n' "$canopy_grofe_dir" >&2
    return 1
  fi
  while [ "$canopy_grofe_extras" -gt 0 ]; do
    set -- "$@" --file "$1"
    shift
    canopy_grofe_extras=$((canopy_grofe_extras - 1))
  done

  canopy_grofe_xdg="$(mktemp -d)" || return 1
  canopy_grofe_rc=0
  canopy_grofe_err="$(XDG_CONFIG_HOME="$canopy_grofe_xdg" \
    "$canopy_grofe_bin" show-config "$@" 2>&1 >/dev/null)" || canopy_grofe_rc=$?
  rmdir "$canopy_grofe_xdg" 2>/dev/null || true

  if [ "$canopy_grofe_rc" -ne 0 ] || [ -n "$canopy_grofe_err" ]; then
    [ -n "$canopy_grofe_err" ] && printf '%s\n' "$canopy_grofe_err" >&2
    return 1
  fi
  return 0
}
