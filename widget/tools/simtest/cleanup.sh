#!/usr/bin/env bash
# Stop every stray test process: runners, simulators, monkeydo.  Then put the simulator's settings
# back as they were before a run changed them (see restore_ini() in ciqsim.py), if a run was cut short
# before it could do that itself.
# Only python processes count as runners - matching the script name alone also matches the shell
# that is invoking this, and killing that kills the caller.  Only processes in this network count:
# a sandbox (sandbox.sh) has a network of its own, and stops what is in it when it ends.
NET=$(readlink /proc/self/ns/net)
ours() { [ "$(readlink "/proc/$1/ns/net" 2> /dev/null)" = "$NET" ]; }
runners() { for p in $(ps -eo pid,comm,args | awk '$2 ~ /^python/ && /run\.py/ {print $1}'); do ours "$p" && echo "$p"; done; }
simulators() { for p in $(ps -eo pid,stat,comm | awk '$3=="simulator" && $2 !~ /^Z/ {print $1}'); do ours "$p" && echo "$p"; done; }
for p in $(runners); do kill "$p" 2>/dev/null && echo "stopped runner $p"; done
sleep 2
for p in $(simulators); do kill "$p" 2>/dev/null && echo "stopped simulator $p"; done
sleep 3
for p in $(simulators); do kill -9 "$p" 2>/dev/null; done
for p in $(pgrep -f 'garmin.monkeybrains.monkeydodeux'); do ours "$p" && kill -INT "$p" 2>/dev/null; done
sleep 1
echo "runners left: $(runners | wc -l)"
echo "simulators left: $(simulators | wc -l)"
HERE=$(cd "$(dirname "$0")" && pwd)
BACKUP="${CIQ_WORK:-$HERE/work}/simulator.ini.before"
if [ -z "${CIQ_SANDBOX:-}" ] && [ -f "$BACKUP" ] && [ -z "$(simulators)" ]; then
  cp -p "$BACKUP" "$HOME/.Garmin/ConnectIQ/simulator.ini" && rm -f "$BACKUP" && echo "restored the simulator's settings"
fi
