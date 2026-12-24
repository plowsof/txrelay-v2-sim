#!/bin/bash
# usage: box3-run.sh ARM...   Runs the named arms, JOBS at a time (default 2), and leaves one JSON result per arm in ~/results.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$HOME/results"
cd "$HOME/monerosim"
one() {
  local config=$HERE/configs/$1.yaml
  [ -f "$config" ] || config=$HERE/configs/$1-125.yaml
  MONEROSIM_SKIP_MONERO_CHECK=1 ./run_sim.sh --config "$config" --ksm --no-monitor \
    --run-dir-file "$HOME/results/$1.dir" > "$HOME/results/$1.log" 2>&1
  echo "$1 exit $?"
  python3 "$HERE/analyze.py" --settle "${SETTLE:-600}" "$(cat "$HOME/results/$1.dir")" > "$HOME/results/$1.json"
  case $1 in v1|v2|mixed) ;; *) python3 "$HERE/requests.py" --settle "${SETTLE:-600}" --csv "$HOME/results/$1" "$(cat "$HOME/results/$1.dir")" > "$HOME/results/$1.requests.json" ;; esac
}
# Start a minute apart, and never more than JOBS at once.
for arm in "$@"; do
  while (( $(jobs -rp | wc -l) >= ${JOBS:-2} )); do wait -n; done
  one "$arm" & sleep 60
done
wait
