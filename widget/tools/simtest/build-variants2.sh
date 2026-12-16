#!/usr/bin/env bash
# Builds the simulator test variants for the automated run: fullmem devices use the plain-http mock
# (http://127.0.0.1:8123), lowmem devices the TLS mock (https://127.0.0.1:8124).  The wifi* and bg* variants
# use the TLS mock on every device: Wi-Fi/LTE execution and the background refresh refuse plain http.
#
# The nested groups' variants are built for some devices only (ONLY below), among them instincte45mm -
# a full-memory device of 128 kB with a sub-window, built for these alone, and as a release build (what
# decides how many entities fit there is the build's size).  A variant whose name ends in "rel" is a
# release build on the full-memory devices too.
set -u
# usage: [SRC=<widget dir>] [NAMES="nested big"] build-variants2.sh   (SRC defaults to the widget this folder
#        is in; NAMES builds those variants only) -> work/variants2/
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${CIQ_WORK:-$HERE/work}
SRC=${SRC:-$(cd "$HERE/../.." && pwd)}    # the widget directory
OUT=${OUT:-$WORK/variants2}; mkdir -p "$OUT"
declare -A V
V[base]=""
V[lockyn]="lockConfirmation=1"
V[lockpin]="lockConfirmation=2 lockPin=1234"
V[lockpin-bad]="lockConfirmation=2 lockPin=12a"
V[wifi]="wifiLteExecution=true"
V[wifi-lockyn]="wifiLteExecution=true lockConfirmation=1"
V[wifi-lockpin]="wifiLteExecution=true lockConfirmation=2 lockPin=1234"
V[wifi-close]="wifiLteExecution=true closeAfterAction=true"
V[closeauto]="closeAfterAction=true autoCloseSeconds=60 useListView=true"
V[refresh]="refresh=true useListView=true"
V[http-bad]="host=http://localhost.example.com"
V[http-userinfo]="host=http://localhost:8123@evil.example.com"
V[http-upper]="host=http://LOCALHOST:8123"
V[http-localhost]="host=http://localhost:8123"
V[battery]="report_battery_id=sim_watch"
V[nologin]="accessToken="
# nested groups: group.nested of the mock (card and list style); group.big, which the scenarios fill
# with a long list of their own (fr255: debug and release; instincte45mm: a tree near its capacity)
V[nested]="group=nested"
V[nestedlist]="group=nested useListView=true"
V[big]="group=big"
V[bigrel]="group=big"
# the background refresh (BackgroundRefresh.mc): on, and on with "Refresh on show" - its runs replace
# both refreshes at launch while their data is fresh
V[bg]="backgroundRefresh=5"
V[bgrefresh]="backgroundRefresh=5 refresh=true"
FULL="fenix7x venusq2 edge1040 fr255"
LOW="instinct2x vivoactive3"
declare -A ONLY
ONLY[nested]="fenix7x venusq2 edge1040 instincte45mm instinct2x vivoactive3"
ONLY[nestedlist]="fenix7x venusq2 edge1040"
ONLY[big]="fr255 instincte45mm"
ONLY[bigrel]="fr255"
ONLY[bg]="fenix7x instincte45mm instinct2x"
ONLY[bgrefresh]="fenix7x"
RELEASE_FULL="instincte45mm"        # full-memory devices that get release builds only
{
for name in ${NAMES:-"${!V[@]}"}; do
  read -r -a extra <<< "${V[$name]}"
  # fullmem: plain http (loopback feature), debug builds - except wifi*, see the top of this file
  host=http://127.0.0.1:8123
  case "$name" in wifi*|bg*) host=https://127.0.0.1:8124 ;; esac
  made=""
  for dev in ${ONLY[$name]:-$FULL $LOW}; do
    case " $LOW " in
      *" $dev "*)
        # lowmem: https to the TLS mock, release builds (the http-* variants keep their host: they test
        # the rejection)
        dir="$OUT/tl-$name"; mode=release
        case "$made" in *tl*) ;; *)
          "$HERE/mkvariant.sh" "$SRC" "$dir" host=https://127.0.0.1:8124 accessToken=TESTTOKEN group=garmin "${extra[@]}" > /dev/null
          made="$made tl" ;; esac ;;
      *)
        dir="$OUT/tw-$name"; mode=debug
        case " $RELEASE_FULL " in *" $dev "*) mode=release ;; esac
        case "$name" in *rel) mode=release ;; esac
        case "$made" in *tw*) ;; *)
          "$HERE/mkvariant.sh" "$SRC" "$dir" host=$host accessToken=TESTTOKEN group=garmin "${extra[@]}" > /dev/null
          made="$made tw" ;; esac ;;
    esac
    out="$OUT/$name-$dev.prg"; rm -f "$out"; log=$("$HERE/build.sh" "$dir" "$dev" "$out" "$mode")
    if [ -f "$out" ]; then echo "OK   $name $dev $mode"; else echo "FAIL $name $dev $mode"; echo "$log" | grep -i error | head -3; fi
  done
done
# plain-http base for the lowmem devices (expected: "Check settings, invalid url")
"$HERE/mkvariant.sh" "$SRC" "$OUT/tw-base" host=http://127.0.0.1:8123 accessToken=TESTTOKEN group=garmin > /dev/null
for dev in $LOW; do
  out="$OUT/http-base-$dev.prg"; rm -f "$out"; log=$("$HERE/build.sh" "$OUT/tw-base" "$dev" "$out" release)
  if [ -f "$out" ]; then echo "OK   http-base $dev release"; else echo "FAIL http-base $dev release"; fi
done
} > "$OUT/BUILD-RESULTS.txt" 2>&1
echo "done: $(grep -c '^OK' "$OUT/BUILD-RESULTS.txt") ok, $(grep -c '^FAIL' "$OUT/BUILD-RESULTS.txt") failed"
