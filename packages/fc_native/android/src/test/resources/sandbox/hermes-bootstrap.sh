umask 077
__hermes_snap_tmp=$(mktemp /tmp/hermes-snap-probe.sh.tmp.XXXXXXXXXX) || exit 1
{ ( unset ${!HERMES_SESSION_*} ${!HERMES_CRON_AUTO_DELIVER_*} AI_AGENT HERMES_AGENT HERMES_DELEGATED_CHILD_CONTEXT HERMES_CRON_SESSION ${!HERMES_RPC_*} HERMES_KERNEL_DIR HERMES_UI_SESSION_ID 2>/dev/null; builtin export -n SHELLOPTS BASHOPTS 2>/dev/null; export -p; ) || true; } >| "$__hermes_snap_tmp"
__hermes_fns=$(declare -F | awk '{print $3}' | grep -vE '^_[^_]') || true
[ -n "$__hermes_fns" ] && declare -f $__hermes_fns >> "$__hermes_snap_tmp" 2>/dev/null || true
alias -p >> "$__hermes_snap_tmp"
echo 'shopt -s expand_aliases' >> "$__hermes_snap_tmp"
echo 'set +e' >> "$__hermes_snap_tmp"
echo 'set +u' >> "$__hermes_snap_tmp"
mv -f "$__hermes_snap_tmp" /tmp/hermes-snap-probe.sh || rm -f "$__hermes_snap_tmp"
builtin cd -- /root 2>/dev/null || true
printf '\n__HERMES''_CWD_probe__%s__HERMES''_CWD_probe__\n' "$(pwd -P)"
