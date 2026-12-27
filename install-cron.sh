#!/usr/bin/env bash
# Run the monitor every five minutes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tag="# linux-server-monitor"
job="*/5 * * * * cd '$here' && ./monitor.sh > last-run.log 2>&1 $tag"
# Keep every other cron job, and replace ours if it is already there
{ crontab -l 2>/dev/null | grep -vF "$tag" || true; echo "$job"; } | crontab -
echo "Scheduled every five minutes. The latest result is in $here/last-run.log"
