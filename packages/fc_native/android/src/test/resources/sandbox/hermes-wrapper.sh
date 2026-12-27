source /tmp/hermes-snap-probe.sh >/dev/null 2>&1 || true
export AI_AGENT="${AI_AGENT:-hermes-agent}" HERMES_AGENT="${HERMES_AGENT:-true}"
export GIT_PAGER="${GIT_PAGER:-cat}" PAGER="${PAGER:-cat}"
builtin cd -- /root 2>/dev/null || { __hermes_d=/root
while [ -n "$__hermes_d" ] && ! builtin cd -- "$__hermes_d" 2>/dev/null; do
  case $__hermes_d in /*/*|[!/]*/*) __hermes_d=${__hermes_d%/*};; /?*) __hermes_d=/;; *) __hermes_d=;; esac
done
[ -n "$__hermes_d" ] || builtin cd -- "$HOME" 2>/dev/null || builtin cd / || exit 126
printf '\n__HERMES''_CWDFB_probe__%s__HERMES''_CWDFB_probe__\n' "$(pwd -P)"; }
eval '@COMMAND@

__hermes_rc=$? __hermes_ps=("${PIPESTATUS[@]}"); (exit $__hermes_rc) && :'
__hermes_ec=$?
umask 077
__hermes_snap_tmp=$(mktemp /tmp/hermes-snap-probe.sh.tmp.XXXXXXXXXX) && { { ( unset ${!HERMES_SESSION_*} ${!HERMES_CRON_AUTO_DELIVER_*} AI_AGENT HERMES_AGENT HERMES_DELEGATED_CHILD_CONTEXT HERMES_CRON_SESSION ${!HERMES_RPC_*} HERMES_KERNEL_DIR HERMES_UI_SESSION_ID 2>/dev/null; builtin export -n SHELLOPTS BASHOPTS 2>/dev/null; export -p; ) || true; } >| "$__hermes_snap_tmp" && mv -f "$__hermes_snap_tmp" /tmp/hermes-snap-probe.sh; } 2>/dev/null || rm -f "$__hermes_snap_tmp" 2>/dev/null || true
printf '\n__HERMES''_PIPE_probe__%s__HERMES''_PIPE_probe__\n' "${__hermes_ps[*]-}"
printf '\n__HERMES''_CWD_probe__%s__HERMES''_CWD_probe__\n' "$(pwd -P)"
exit $__hermes_ec
