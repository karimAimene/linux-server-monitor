#!/usr/bin/env bash
# Tests with pretend disks, memory and services, so the result does not depend on this machine.
set -uo pipefail
cd "$(dirname "$0")/.." || exit
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/proc"
export PATH="$tmp/bin:$PATH" PROC="$tmp/proc" T="$tmp"

fake() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
# shellcheck disable=SC2016
{
fake df 'echo header; echo "/dev/sda1 100 50 50 $(cat $T/disk)% /"; echo "/dev/sdb1 100 50 50 10% /my data"'
fake systemctl '[ "$2" = good ] && echo active || { echo inactive; exit 3; }'
fake mail '[ -e $T/mail-broken ] && exit 1; { echo "$@"; cat; } >> $T/mailbox'
}
fake nproc 'echo 2'
memory() { printf 'MemTotal: 1000 kB\nMemAvailable: %s kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n' "$1" > "$tmp/proc/meminfo"; }
healthy() { echo 40 > "$tmp/disk"; memory 600; echo "0.10 0.10 0.10 1/1 1" > "$tmp/proc/loadavg"; echo "STATE_DIR=$tmp/state MAIL_TO=me@example.com SERVICES=good" > "$tmp/conf"; }
run() { output=$(./monitor.sh -c "$tmp/conf" 2>&1); code=$?; }

failed=0 total=0
is() { total=$((total + 1)); if [[ $2 == "$3" ]]; then echo "ok      $1"; else echo "FAILED  $1: expected '$3', got '$2'"; echo "$output"; failed=1; fi; }
has() { [[ $output == *"$1"* ]] && echo yes || echo no; }
mails() { grep -c "server alert" "$tmp/mailbox" 2>/dev/null || true; }

healthy; run
is "a healthy server passes" "$code" 0
is "a mount point with a space is read whole" "$(has 'disk /my data')" yes
is "no email when all is well" "$([[ -e $tmp/mailbox ]] && echo yes || echo no)" no

echo 91 > "$tmp/disk"; run
is "a full disk fails" "$code" 1
is "a new problem sends one email" "$(mails)" 1
echo 92 > "$tmp/disk"; run
is "the same problem sends no second email" "$code $(mails)" "1 1"
echo 40 > "$tmp/disk"; run
is "the end of a problem sends an email" "$code $(mails)" "0 2"
is "and says it is solved" "$(has Solved)" yes

touch "$tmp/mail-broken"; memory 20; run
is "low memory fails" "$(has 'ALERT  memory')" yes
rm "$tmp/mail-broken"; run
is "an email that failed is sent again" "$(mails)" 3

healthy; echo "9.00 9.00 9.00 1/1 1" > "$tmp/proc/loadavg"; run
is "a high load fails" "$(has 'ALERT  load')" yes
healthy; echo 'SERVICES="good bad" PORTS="127.0.0.1:1"' >> "$tmp/conf"; run
is "a stopped service fails" "$(has 'ALERT  service bad')$(has 'ok     service good')" yesyes
is "a closed port fails" "$(has 'ALERT  port 127.0.0.1:1')" yes
echo 'DISK_MAX=lots' >> "$tmp/conf"; run
is "a wrong setting is explained" "$code$(has 'DISK_MAX must be')" 2yes
echo; echo "$total checks"; exit "$failed"
