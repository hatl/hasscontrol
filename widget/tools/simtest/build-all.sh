#!/usr/bin/env bash
# Every build the automated run needs, from this tree and from releases 2.3.0 and 3.1.0: the settings
# variants, the date/time variants and the builds of the older releases (3.1.0: the update with nested
# groups in the stored list).  Takes a quarter of an hour.
# usage: build-all.sh          then: runall.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${CIQ_WORK:-$HERE/work}
OUT=${OUT:-$WORK/variants2}
"$HERE/build-variants2.sh"
"$HERE/build-dt-variants.sh"
"$HERE/build-master.sh" | tee "$OUT/BUILD-MASTER-RESULTS.txt"
REF=v3.1.0 NAME=v310 "$HERE/build-master.sh" | tee "$OUT/BUILD-V310-RESULTS.txt"
RESULTS="$OUT/BUILD-RESULTS.txt $OUT/BUILD-DT-RESULTS.txt $OUT/BUILD-MASTER-RESULTS.txt $OUT/BUILD-V310-RESULTS.txt"
# shellcheck disable=SC2086
FAILS=$(cat $RESULTS 2>/dev/null | grep -c '^FAIL')
if [ "$FAILS" -gt 0 ]; then
  echo "===== $FAILS builds failed ====="
  # shellcheck disable=SC2086
  cat $RESULTS | grep -A3 '^FAIL'
  exit 1
fi
echo "===== all builds ok ====="
