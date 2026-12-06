#!/usr/bin/env bash
# start|stop|status the private X display the automated runs use (:5 by default, CIQ_DISPLAY).
#
# A run must not show on the desktop: it would come up on your screen every time, and with
# `runall.sh -j` once per job.  So the display is the first of these that the machine has:
#  - a rootful Xwayland on a compositor of its own that shows nothing: sway on the wlroots headless
#    backend, its socket in a folder of its own;
#  - Xvfb, an X server that draws into memory only (what the Garmin dev container has);
#  - a rootful Xwayland on the desktop's own Wayland compositor: a window on the desktop.
# Look at the screenshots in work/results/ instead.  CIQ_SHOW=1 skips the first two, to watch a run
# on the desktop.
#
# The harness starts the display by itself when it is missing; this is for stopping it.  Only a
# display in this network counts: a sandbox (sandbox.sh) has a network of its own, and its own display.
# CIQ_GEOMETRY (1400x1000) is its size: the largest devices (Edge 1050, Montana) need 1600x1500.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${CIQ_WORK:-$HERE/work}
DISP=${CIQ_DISPLAY:-:5}
GEOMETRY=${CIQ_GEOMETRY:-1400x1000}
RUN="${TMPDIR:-/tmp}/ciq-display-$(id -u)-${DISP#:}"      # the hidden compositor's runtime folder
NET=$(readlink /proc/self/ns/net)
ours() { [ "$(readlink "/proc/$1/ns/net" 2> /dev/null)" = "$NET" ]; }
xpid() {
  for p in $(ps -eo pid,args | awk -v d="$DISP" '($2 ~ /(^|\/)(Xwayland|Xvfb)$/) && $3 == d {print $1}'); do
    ours "$p" && echo "$p"
  done
}
spid() {
  for p in $(ps -eo pid,args | awk -v c="$RUN/sway.conf" '($2 ~ /(^|\/)sway$/) && $4 == c {print $1}'); do
    ours "$p" && echo "$p"
  done
}
socket() { ls "$RUN" 2>/dev/null | grep -E '^wayland-[0-9]+$' | head -1; }
case "${1:-status}" in
  start)
    if [ -z "$(xpid)" ]; then
      mkdir -p "$WORK"
      SOCK=
      if [ -z "${CIQ_SHOW:-}" ] && command -v sway > /dev/null && command -v Xwayland > /dev/null; then
        mkdir -p "$RUN" && chmod 700 "$RUN"
        if [ -z "$(spid)" ]; then
          rm -f "$RUN"/wayland-*
          # No X server of its own (the rootful one below is the display), no background helper;
          # floating, so that the display keeps the size it asks for.
          printf '%s\n' 'xwayland disable' 'swaybg_command -' 'default_border none' \
            'for_window [title=".*"] floating enable' 'output HEADLESS-1 resolution 1920x1600' > "$RUN/sway.conf"
          env -u WAYLAND_DISPLAY -u DISPLAY -u SWAYSOCK -u I3SOCK \
            XDG_RUNTIME_DIR="$RUN" WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 \
            setsid nohup sway -c "$RUN/sway.conf" > "$WORK/sway.log" 2>&1 < /dev/null &
        fi
        for _ in $(seq 40); do SOCK=$(socket); [ -n "$SOCK" ] && break; sleep 0.25; done
        [ -n "$SOCK" ] || echo "the hidden compositor did not come up (see $WORK/sway.log)"
      fi
      if [ -n "$SOCK" ]; then
        XDG_RUNTIME_DIR="$RUN" WAYLAND_DISPLAY="$SOCK" \
          setsid nohup Xwayland "$DISP" -geometry "$GEOMETRY" -noreset > "$WORK/xwayland.log" 2>&1 < /dev/null &
      elif command -v Xvfb > /dev/null && { [ -z "${CIQ_SHOW:-}" ] || ! command -v Xwayland > /dev/null; }; then
        [ -n "${CIQ_SHOW:-}" ] && echo "CIQ_SHOW=1 needs Xwayland, which is not installed: the display is Xvfb, which shows nothing"
        # -wr: a white root window instead of a black one.  The OCR inverts an image that is mostly
        # dark (the watch screens), and a simulator menu read on a black ground was inverted with it.
        setsid nohup Xvfb "$DISP" -screen 0 "${GEOMETRY}x24" -wr -nolisten tcp -noreset > "$WORK/xvfb.log" 2>&1 < /dev/null &
      elif command -v Xwayland > /dev/null; then
        setsid nohup Xwayland "$DISP" -geometry "$GEOMETRY" -noreset > "$WORK/xwayland.log" 2>&1 < /dev/null &
      else
        echo "no X server for the display: install Xvfb, or Xwayland (and sway, to keep it off the desktop)"
        exit 1
      fi
      sleep 1
    fi ;;
  stop)
    for p in $(xpid); do
      name=$(ps -o comm= -p "$p")
      kill "$p" && echo "stopped $name $DISP (pid $p)"
    done
    for p in $(spid); do kill "$p" && echo "stopped its compositor (pid $p)"; done ;;
esac
X=$(xpid)
SERVER=$( [ -n "$X" ] && ps -o comm= -p "${X%%[[:space:]]*}")
if [ -z "$X" ]; then where="not running"
elif [ "$SERVER" = Xvfb ]; then where="pid $X, in memory only (Xvfb shows nothing)"
elif [ -n "$(spid)" ]; then where="pid $X, hidden (CIQ_SHOW=1 at its start shows it on the desktop)"
else where="pid $X, a window on the desktop"; fi
printf '%s %s: %s\n' "${SERVER:-display}" "$DISP" "$where"
