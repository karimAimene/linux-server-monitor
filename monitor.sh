#!/usr/bin/env bash
# Checks this server and alerts when something changes.
# Usage: ./monitor.sh [-c FILE]      Exit code: 0 all good, 1 a check failed, 2 wrong setup
set -uo pipefail
export LC_ALL=C
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

DISK_MAX=85 INODES_MAX=85 MEMORY_MAX=90 SWAP_MAX=50 LOAD_MAX=1.5 SERVICES="" PORTS="" MAIL_TO=""
STATE_DIR=$here/state
PROC=${PROC:-/proc} # changed by the tests
config=$here/monitor.conf

problems=""  # one "name<TAB>message" per line
report() { # ok|ALERT, name, message
  printf '%-6s %-24s %s\n' "$1" "$2" "$3"
  if [[ $1 == ALERT ]]; then problems+="$2"$'\t'"$3"$'\n'; fi
}
above() { # name, value, limit, message
  if (( $2 >= $3 )); then report ALERT "$1" "$4, limit $3%"; else report ok "$1" "$4"; fi
}

# Real disks only: read-only images such as snaps are always 100% full
list_filesystems() { df -P "$@" -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null | tail -n +2; }

check_disks() {
  local used mount
  while read -r _ _ _ _ used mount; do
    [[ $used == *% ]] && above "disk $mount" "${used%\%}" "$DISK_MAX" "$used used"
  done < <(list_filesystems)
  while read -r _ _ _ _ used mount; do
    [[ $used == *% ]] && above "inodes $mount" "${used%\%}" "$INODES_MAX" "$used used"
  done < <(list_filesystems -i)
}

check_memory() {
  local total free swap_total swap_free
  read -r total free swap_total swap_free < <(awk '
    /^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} /^SwapTotal:/ {st=$2} /^SwapFree:/ {sf=$2}
    END {print t+0, a+0, st+0, sf+0}' "$PROC/meminfo")
  if (( total == 0 )); then report ALERT memory "cannot read $PROC/meminfo"; return; fi
  local used=$(( (total - free) * 100 / total ))
  above memory "$used" "$MEMORY_MAX" "$used% used"
  if (( swap_total )); then
    used=$(( (swap_total - swap_free) * 100 / swap_total ))
    above swap "$used" "$SWAP_MAX" "$used% used"
  fi
}

check_load() {
  local load cpus
  read -r _ _ load _ < "$PROC/loadavg"
  cpus=$(nproc)
  if awk -v l="$load" -v c="$cpus" -v m="$LOAD_MAX" 'BEGIN {exit !(l / c >= m)}'; then
    report ALERT load "$load on $cpus processors, limit $LOAD_MAX each"
  else
    report ok load "$load on $cpus processors"
  fi
}

check_services() {
  local s state
  for s in $SERVICES; do
    state=$(systemctl is-active "$s" 2>&1)
    if [[ $state == active ]]; then report ok "service $s" running; else report ALERT "service $s" "$(head -n 1 <<< "$state")"; fi
  done
}

check_ports() {
  local p
  for p in $PORTS; do
    # The address is passed as arguments, so it is never run as code
    if timeout 5 bash -c 'exec 3<> "/dev/tcp/$0/$1"' "${p%:*}" "${p##*:}" 2> /dev/null; then report ok "port $p" answers; else report ALERT "port $p" "no answer"; fi
  done
}

# Alert once when a problem starts and once when it ends, not every five minutes in between
notify() {
  local old="" new started ended message=""
  mkdir -p "$STATE_DIR" || return 2
  [[ -f $STATE_DIR/problems ]] && old=$(<"$STATE_DIR/problems")
  new=$(cut -f1 <<< "${problems%$'\n'}")
  started=$(comm -13 <(sort <<< "$old") <(sort <<< "$new") | sed '/^$/d')
  ended=$(comm -23 <(sort <<< "$old") <(sort <<< "$new") | sed '/^$/d')
  if [[ -n $started ]]; then message+="New problems:"$'\n'$(while IFS=$'\t' read -r name text; do
      grep -qxF -- "$name" <<< "$started" && echo "  $name: $text"; done <<< "$problems")$'\n'; fi
  if [[ -n $ended ]]; then message+="Solved:"$'\n'$(while read -r name; do echo "  $name"; done <<< "$ended")$'\n'; fi
  if [[ -n $message ]]; then
    printf '\n%s' "$message"
    if [[ -n $MAIL_TO ]] && ! mail -s "$(hostname): server alert" "$MAIL_TO" <<< "$message"; then
      echo "The email could not be sent. It will be tried again on the next run." >&2
      return 1 # keep the old state, so the alert is not lost
    fi
  fi
  printf '%s\n' "$new" > "$STATE_DIR/problems"
}

main() {
  while getopts c: option; do
    case $option in c) config=$OPTARG ;; *) sed -n '3s/^# //p' "${BASH_SOURCE[0]}" >&2; return 2 ;; esac
  done
  if [[ -f $config ]]; then
    # shellcheck disable=SC1090
    source "$config" || return 2
  elif [[ $config != "$here/monitor.conf" ]]; then
    echo "Cannot read $config" >&2; return 2
  fi
  local name
  for name in DISK_MAX INODES_MAX MEMORY_MAX SWAP_MAX; do
    [[ ${!name} =~ ^[0-9]+$ ]] || { echo "$name must be a whole number, not '${!name}'" >&2; return 2; }
  done
  [[ $LOAD_MAX =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "LOAD_MAX must be a number, not '$LOAD_MAX'" >&2; return 2; }

  echo "$(hostname), $(date '+%Y-%m-%d %H:%M')"
  check_disks
  check_memory
  check_load
  check_services
  check_ports
  notify || return
  [[ -z $problems ]]
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
