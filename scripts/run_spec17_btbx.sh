#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRACE_DIR="${TRACE_DIR:-$ROOT_DIR/dpc3_traces}"
TRACE_LIST="$ROOT_DIR/scripts/dpc3_max_simpoint.txt"
TRACE_BASE_URL="${TRACE_BASE_URL:-https://dpc3.compas.cs.stonybrook.edu/champsim-traces/speccpu}"
WARM_M="${WARM_M:-50}"
SIM_M="${SIM_M:-50}"
JOBS="${JOBS:-1}"
BINARY="hashed_perceptron-BTBX-no-next_line-spp_dev-no-lru-1core"

usage() {
  cat <<'EOF'
Usage: scripts/run_spec17_btbx.sh [--download-only] [--run-only] [--collect-only]

Environment:
  TRACE_DIR       Trace directory. Default: ./dpc3_traces
  TRACE_BASE_URL  DPC3 SPEC CPU2017 trace URL.
  WARM_M          Warmup instructions in millions. Default: 50
  SIM_M           Simulation instructions in millions. Default: 50
  JOBS            Parallel simulation count. Default: 1
EOF
}

download_only=0
run_only=0
collect_only=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --download-only) download_only=1; shift ;;
    --run-only) run_only=1; shift ;;
    --collect-only) collect_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

if (( download_only + run_only + collect_only > 1 )); then
  echo "Only one mode flag may be used." >&2
  exit 1
fi

download_traces() {
  mkdir -p "$TRACE_DIR"
  while read -r trace; do
    [[ -n "$trace" ]] || continue
    wget -q --show-progress -P "$TRACE_DIR" -c "$TRACE_BASE_URL/$trace"
  done < "$TRACE_LIST"
}

run_traces() {
  if [[ ! -x "$ROOT_DIR/bin/$BINARY" ]]; then
    (cd "$ROOT_DIR" && bash build_champsim.sh hashed_perceptron BTBX no next_line spp_dev no lru 1)
  fi

  local running=0
  while read -r trace; do
    [[ -n "$trace" ]] || continue
    if [[ ! -f "$TRACE_DIR/$trace" ]]; then
      echo "Missing trace: $TRACE_DIR/$trace" >&2
      exit 1
    fi

    local result="$ROOT_DIR/results_${SIM_M}M/${trace}-${BINARY}.txt"
    if [[ -s "$result" ]] && rg -q '^XXX cumulative-IPC' "$result"; then
      echo "Skipping existing result: $trace"
      continue
    fi

    (
      cd "$ROOT_DIR"
      TRACE_DIR="$TRACE_DIR" bash run_champsim.sh "$BINARY" "$WARM_M" "$SIM_M" "$trace"
    ) &
    ((running+=1))
    if (( running >= JOBS )); then
      wait -n
      ((running-=1))
    fi
  done < "$TRACE_LIST"
  wait
}

collect_metrics() {
  (
    cd "$ROOT_DIR"
    python3 - <<'PY'
from pathlib import Path

root = Path.cwd()
binary = "hashed_perceptron-BTBX-no-next_line-spp_dev-no-lru-1core"
trace_list = root / "scripts" / "dpc3_max_simpoint.txt"
metrics_out = root / "results_spec17_btbx_metrics.csv"
fields = [
    "cumulative-IPC",
    "instructions",
    "cycles",
    "total_mispredicts",
    "total_target_mispredicts1",
    "total_target_mispredicts2",
    "total_direction_mispredicts",
    "BTB_reads:",
    "BTB_writes:",
    "Num_unique_branches",
]

with metrics_out.open("w") as handle:
    handle.write(
        "trace,benchmark,"
        + ",".join(field.rstrip(":") for field in fields)
        + ",btb_mpki,total_mispredict_mpki\n"
    )
    for trace in trace_list.read_text().splitlines():
        result = root / "results_50M" / f"{trace}-{binary}.txt"
        if not result.exists():
            handle.write(f"{trace},ERROR,missing result\n")
            continue

        text = result.read_text(errors="replace")
        if "XXX cumulative-IPC" not in text:
            handle.write(f"{trace},ERROR,incomplete result\n")
            continue

        values = {}
        for line in text.splitlines():
            if not line.startswith("XXX "):
                continue
            parts = line.split()
            key = parts[1]
            if key in fields and len(parts) >= 3:
                values[key] = parts[2]

        instructions = float(values.get("instructions", "0"))
        btb_misses = float(values.get("total_target_mispredicts1", "0"))
        total_mispredicts = float(values.get("total_mispredicts", "0"))
        btb_mpki = btb_misses / (instructions / 1000) if instructions else 0
        total_mpki = total_mispredicts / (instructions / 1000) if instructions else 0
        benchmark = trace.split(".")[1].split("_s-")[0]

        handle.write(
            ",".join(
                [trace, benchmark]
                + [values.get(field, "") for field in fields]
                + [f"{btb_mpki:.6f}", f"{total_mpki:.6f}"]
            )
            + "\n"
        )

print(metrics_out)
PY
  )
}

if (( collect_only )); then
  collect_metrics
elif (( download_only )); then
  download_traces
elif (( run_only )); then
  run_traces
  collect_metrics
else
  download_traces
  run_traces
  collect_metrics
fi
