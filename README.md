# Linux server monitor

A Bash script that checks a Linux server and sends an email when something changes. Made for servers that host databases, where a full disk stops everything.

```
ok     disk /                   51% used
ok     memory                   32% used
ok     load                     0.39 on 4 processors
ok     port localhost:3306      answers
ALERT  port localhost:1521      no answer

New problems:
  port localhost:1521: no answer
```

It checks disks, inodes, memory, swap, load, services and network ports.

**You get one email when a problem starts and one when it ends**, not one every five minutes. If an email can't be sent, it is tried again on the next run.

## Use it

You need Linux with Bash. Checking services needs systemd, and emails need a working `mail` command.

```bash
cp monitor.example.conf monitor.conf    # then set your limits, services and ports
./monitor.sh                            # check now
./install-cron.sh                       # check every five minutes
```

The exit code is 0 when all is well, 1 when a check failed, and 2 when the settings are wrong.

## Tests

```bash
./tests/test.sh
```

The tests use pretend disks, memory and services, so they never touch the real server.
