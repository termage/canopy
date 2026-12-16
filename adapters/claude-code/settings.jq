# The one place canopy reads or writes Claude Code's settings.json. install.sh
# runs it with `jq -e -s -r` over the file's text (a missing or 0-byte file is
# fed as {}, since Claude Code creates the file lazily), and refuses an empty
# result.
#
#   $op       owned    prints yes when a hook of canopy's is there, else no
#             install  drops grofe's hooks and canopy's own, then adds canopy's
#             handoff  drops canopy's hooks and adds none, once grofe has set up
#   $report   canopy's reporter path, the mark of canopy's hooks, and what
#             {report} in hooks.json stands for
#   $hooks    hooks.json, slurped
#
# Hooks are read by structure, .hooks.<event>[].hooks[].command, never as text:
# grofe's words in a permissions rule are not a hook of grofe's. An event left
# with no hooks is removed, and so is a hooks key left empty.

def canopy: contains($report);
def grofe: test("agent report .*--hook claude");
def commands: [(.hooks // {})[][].hooks[].command // ""];
def drop(p):
  map_values(map(.hooks |= map(select(.command // "" | p | not)) | select(.hooks != [])))
  | with_entries(select(.value != []));

if length != 1 then error("settings.json holds \(length) JSON values, not one") else .[0] end
| if $op == "owned" then
    if commands | any(canopy) then "yes" else "no" end
  else
    ((.hooks // {}) | drop(canopy) | if $op == "install" then drop(grofe) else . end) as $kept
    | (if $op == "install"
       then $hooks[0] | map_values(map(.hooks |= map(.command |= (split("{report}") | join($report)))))
       else {} end) as $new
    | .hooks = ($kept + ($new | with_entries(.value = ($kept[.key] // []) + .value)))
    | if .hooks == {} then del(.hooks) else . end
  end
