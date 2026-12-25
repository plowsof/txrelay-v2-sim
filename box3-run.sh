#!/bin/bash
# usage: box3-run.sh ARM...   Runs the named arms, JOBS at a time (default 2), and leaves one JSON result per arm in ~/results.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$HOME/results"
cd "$HOME/monerosim"
one() {
  local config=$HERE/configs/$1.yaml
  [ -f "$config" ] || "$HERE/config.sh" "$1" > /dev/null || return 1
  # The prebuilt package has no Rust compiler, and needs none.
  local build=(); [ -d "$HOME/.cargo" ] || build=(--no-build)
  MONEROSIM_SKIP_MONERO_CHECK=1 ./run_sim.sh --config "$config" --ksm --no-monitor "${build[@]}" \
    --run-dir-file "$HOME/results/$1.dir" > "$HOME/results/$1.log" 2>&1
  echo "$1 exit $?"
  python3 "$HERE/analyze.py" --from-hour "${FROM_HOUR:-5}" --settle "${SETTLE:-600}" "$(cat "$HOME/results/$1.dir")" > "$HOME/results/$1.json"
  case $1 in v1|v2|mixed) ;; *) python3 "$HERE/requests.py" --from-hour "${FROM_HOUR:-5}" --settle "${SETTLE:-600}" --csv "$HOME/results/$1" "$(cat "$HOME/results/$1.dir")" > "$HOME/results/$1.requests.json" ;; esac
  case $1 in stem*) python3 "$HERE/privacy.py" "$(cat "$HOME/results/$1.dir")" > "$HOME/results/$1.privacy.json" ;; esac
}
# Start a minute apart, and never more than JOBS at once. Each run gets its own share of the CPUs: monerosim gives all of
# them to the first run otherwise, and the rest slow each other down.
J=${JOBS:-2}; share=$(( $(nproc) / J )); declare -A slot
for arm in "$@"; do
  while (( $(jobs -rp | wc -l) >= J )); do wait -n; done
  for ((s = 0; s < J; s++)); do [ -n "${slot[$s]:-}" ] && kill -0 "${slot[$s]}" 2>/dev/null || break; done
  (taskset -cp "$((s * share))-$((s * share + share - 1))" "$BASHPID" > /dev/null; one "$arm") & slot[$s]=$!
  sleep "${GAP:-60}"
done
wait
