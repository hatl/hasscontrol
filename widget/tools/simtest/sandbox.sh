#!/usr/bin/env bash
# Run a command with a simulator world of its own, so that several can run side by side.
#
# Only one simulator can exist on a machine: it listens on TCP 1234, keeps its apps under
# /tmp/com.garmin.connectiq and its settings in ~/.Garmin/ConnectIQ/simulator.ini, and does not start
# while the process named in its lock file is alive (wxWidgets' single-instance check; the file is
# $HOME/Sim-<user>).  bubblewrap gives the command a network, a /tmp and a settings folder of its own,
# and a home folder whose top level is its own - with every entry of the real one in it, but not the
# lock file.  Devices, fonts and SDKs are the real ones, read-only; your own simulator.ini is not touched.
#
# The sandbox has no process table of its own: that needs a fresh /proc, which the kernel refuses
# where the existing one is partly covered, as podman and docker cover it in a container.  So ps shows
# the processes of every sandbox, and the harness stops only those of its own network (ciqsim.py,
# display.sh, cleanup.sh).  What the command leaves running in here - the mocks, the X display, a
# simulator - is stopped when it ends, found the same way.
# usage: sandbox.sh <command> [args ...]        (needs bwrap; runall.sh -j uses this)
set -u
G="$HOME/.Garmin/ConnectIQ"
command -v bwrap > /dev/null || { echo "sandbox.sh needs bubblewrap (bwrap)" >&2; exit 2; }
[ $# -gt 0 ] || { echo "usage: sandbox.sh <command> [args ...]" >&2; exit 2; }

# The home folder: a top level of its own, every entry of the real one bound into it, links as links.
HOMEDIR=(--perms 0700 --tmpfs "$HOME")
for e in "$HOME"/* "$HOME"/.[!.]* "$HOME"/..?*; do
  case ${e##*/} in Sim-*) continue ;; esac
  if [ -L "$e" ]; then HOMEDIR+=(--symlink "$(readlink "$e")" "$e")
  elif [ -e "$e" ]; then HOMEDIR+=(--bind "$e" "$e"); fi
done

# The processes in the sandbox's network, from the namespace bubblewrap reports.
INFO=$(mktemp "${TMPDIR:-/tmp}/sandbox-info.XXXXXX") || exit 2
inside() {
  local net
  net=$(sed -n 's/.*"net-namespace": *\([0-9]*\).*/\1/p' "$INFO")
  [ -n "$net" ] && find /proc/[0-9]*/ns/net -maxdepth 0 -lname "net:?$net?" 2> /dev/null | cut -d/ -f3
}
stop_inside() {
  local pids
  pids=$(inside)
  if [ -n "$pids" ]; then
    # shellcheck disable=SC2086
    kill $pids 2> /dev/null
    for _ in $(seq 20); do sleep 0.25; pids=$(inside); [ -z "$pids" ] && break; done
    # shellcheck disable=SC2086
    [ -n "$pids" ] && kill -9 $pids 2> /dev/null
  fi
  rm -f "$INFO"
}
trap stop_inside EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

bwrap --dev-bind / / "${HOMEDIR[@]}" --tmpfs /tmp --unshare-net --die-with-parent \
  --tmpfs "$G" --ro-bind "$G/Devices" "$G/Devices" --ro-bind "$G/Sdks" "$G/Sdks" \
  --ro-bind "$G/Fonts" "$G/Fonts" --ro-bind "$G/current-sdk.cfg" "$G/current-sdk.cfg" \
  --setenv TMPDIR /tmp --setenv CIQ_SANDBOX 1 --info-fd 3 \
  "$@" 3> "$INFO"
