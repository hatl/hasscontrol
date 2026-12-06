#!/usr/bin/env bash
# usage: build.sh <widget-dir> <device> <out.prg> [release] [extra monkeyc args...]
# Builds with the SDK from ~/.Garmin/ConnectIQ/current-sdk.cfg (CIQ_SDK) and the developer key CIQ_KEY, else the
# first that exists of ~/Programme/connectiq-sdk-manager/developer_key and ~/.Garmin/keys/developer_key (where the
# Garmin dev container keeps it); prints the compiler output and build stats. With CIQ_BUILD_VERBOSE=1 it also
# says on stderr which SDK, key, Java and compiler command it uses.
set -u
DIR="$1"; DEV="$2"; OUT="$3"; MODE="${4:-debug}"; shift 4 || shift $#
SDK=${CIQ_SDK:-$(cat "$HOME/.Garmin/ConnectIQ/current-sdk.cfg")}
SDK=${SDK%/}
if [ -n "${CIQ_KEY:-}" ]; then
  KEY=$CIQ_KEY
  [ -f "$KEY" ] || { echo "ERROR: no developer key at $KEY (CIQ_KEY)"; exit 1; }
else
  KEY=
  for k in "$HOME/Programme/connectiq-sdk-manager/developer_key" "$HOME/.Garmin/keys/developer_key"; do
    if [ -f "$k" ]; then KEY=$k; break; fi
  done
  [ -n "$KEY" ] || { echo "ERROR: no developer key at ~/Programme/connectiq-sdk-manager/developer_key or ~/.Garmin/keys/developer_key; set CIQ_KEY to it"; exit 1; }
fi
[ -f "$SDK/bin/monkeybrains.jar" ] || { echo "ERROR: no compiler at $SDK/bin/monkeybrains.jar; set CIQ_SDK, or pick an SDK in the SDK manager (~/.Garmin/ConnectIQ/current-sdk.cfg)"; exit 1; }
EXTRA=()
if [ "$MODE" = "release" ]; then EXTRA=(-r -O2); fi
# Headless: where a launcher icon has to be scaled the compiler uses AWT, which otherwise wants an X
# display - and there is none under sandbox.sh.
CMD=(java -Djava.awt.headless=true -jar "$SDK/bin/monkeybrains.jar" -o "$OUT" -f monkey.jungle -y "$KEY" -d "$DEV"
     -w -l 0 --build-stats 1 ${EXTRA[@]+"${EXTRA[@]}"} "$@")
if [ -n "${CIQ_BUILD_VERBOSE:-}" ]; then
  {
    echo "debug: SDK       $SDK"
    echo "debug: key       $KEY"
    echo "debug: java      $(command -v java || echo 'not found') ($(java -version 2>&1 | head -1))"
    printf 'debug: compiler  cd %q &&' "$DIR"; printf ' %q' "${CMD[@]}"; echo
  } >&2
fi
cd "$DIR" && "${CMD[@]}" 2>&1
