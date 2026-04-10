#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TRACE_DIR="${TRACE_DIR:-$ROOT_DIR/dpc3_traces}"
JOBS="${JOBS:-1}"
WARM_M="${WARM_M:-50}"
SIM_M="${SIM_M:-50}"

all_workloads=(
  client_001 client_002 client_003 client_004 client_005 client_006 client_007 client_008
  server_001 server_002 server_003 server_004 server_009 server_010 server_011 server_012
  server_013 server_014 server_015 server_016 server_017 server_018 server_019 server_020
  server_021 server_022 server_023 server_024 server_025 server_026 server_027 server_028
  server_029 server_030 server_031 server_032 server_033 server_034 server_035 server_036
  server_037 server_038 server_039
)

btbs=(convBTB pdede BTBX)
prefetchers=(no fdip)

usage() {
  cat <<'EOF'
Usage: scripts/reproduce_btbx.sh [--build-only] [--run-only] [--collect-only]
                                 [--workloads name[,name...]] [--jobs N]

Environment:
  TRACE_DIR   Trace directory. Default: ./dpc3_traces
  WARM_M      Warmup instructions in millions. Default: 50
  SIM_M       Simulation instructions in millions. Default: 50
  JOBS        Parallel run count for simulations. Default: 1

This script reproduces the artifact workflow for Figures 4/9/10 by:
1. Building six ChampSim binaries:
   - convBTB/pdede/BTBX with no L1I prefetcher
   - convBTB/pdede/BTBX with fdip L1I prefetcher
2. Running the selected workload/configuration matrix
3. Aggregating simulator output into collectStats/all_res
EOF
}

build_only=0
run_only=0
collect_only=0
selected_workloads=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-only)
      build_only=1
      shift
      ;;
    --run-only)
      run_only=1
      shift
      ;;
    --collect-only)
      collect_only=1
      shift
      ;;
    --workloads)
      IFS=',' read -r -a selected_workloads <<<"$2"
      shift 2
      ;;
    --jobs)
      JOBS="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if (( build_only + run_only + collect_only > 1 )); then
  echo "Only one of --build-only, --run-only, or --collect-only may be used." >&2
  exit 1
fi

if [[ ${#selected_workloads[@]} -eq 0 ]]; then
  workloads=("${all_workloads[@]}")
else
  workloads=("${selected_workloads[@]}")
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Missing required command: $1" >&2
    exit 1
  }
}

set_ifetch_buffer() {
  local value="$1"
  sed -i -E \
    's@^([[:space:]]*CORE_BUFFER IFETCH_BUFFER\{"IFETCH_BUFFER", ).*(\};)$@\1'"$value"'\2@' \
    "$ROOT_DIR/inc/ooo_cpu.h"
}

restore_ifetch_buffer() {
  set_ifetch_buffer '/*128*/FETCH_WIDTH*2'
}

build_binary() {
  local btb="$1"
  local l1i_pref="$2"
  local buffer_value='/*128*/FETCH_WIDTH*2'
  if [[ "$l1i_pref" == "fdip" ]]; then
    buffer_value='128'
  fi

  set_ifetch_buffer "$buffer_value"
  (
    cd "$ROOT_DIR"
    bash build_champsim.sh hashed_perceptron "$btb" "$l1i_pref" next_line spp_dev no lru 1
  )
}

run_one() {
  local workload="$1"
  local trace_name="$2"
  local btb="$3"
  local l1i_pref="$4"
  local binary="hashed_perceptron-${btb}-${l1i_pref}-next_line-spp_dev-no-lru-1core"
  local result_file="$ROOT_DIR/results_${SIM_M}M/${trace_name}-${binary}.txt"
  if [[ -s "$result_file" ]]; then
    echo "Skipping existing result: $result_file"
    return 0
  fi
  (
    cd "$ROOT_DIR"
    TRACE_DIR="$TRACE_DIR" bash run_champsim.sh "$binary" "$WARM_M" "$SIM_M" "$trace_name"
  )
}

run_matrix() {
  if [[ ! -d "$TRACE_DIR" ]]; then
    echo "Trace directory not found: $TRACE_DIR" >&2
    exit 1
  fi

  local running=0
  for workload in "${workloads[@]}"; do
    for l1i_pref in "${prefetchers[@]}"; do
      for btb in "${btbs[@]}"; do
        local found_trace=0
        for trace_name in "${workload}.champsimtrace.xz" "${workload}.champsimtrace.gz"; do
          if [[ -f "$TRACE_DIR/$trace_name" ]]; then
            run_one "$workload" "$trace_name" "$btb" "$l1i_pref" &
            ((running+=1))
            if (( running >= JOBS )); then
              wait -n
              ((running-=1))
            fi
            found_trace=1
            break
          fi
        done
        if (( ! found_trace )); then
          echo "Missing trace for workload: $workload" >&2
          exit 1
        fi
      done
    done
  done
  wait
}

collect_results() {
  (
    cd "$ROOT_DIR/collectStats"
    bash getResults.sh
  )
}

main() {
  require_cmd perl
  require_cmd bash
  if (( ! collect_only )); then
    require_cmd make
    require_cmd g++
  fi

  trap restore_ifetch_buffer EXIT

  if (( collect_only )); then
    collect_results
    exit 0
  fi

  if (( ! run_only )); then
    for l1i_pref in "${prefetchers[@]}"; do
      for btb in "${btbs[@]}"; do
        build_binary "$btb" "$l1i_pref"
      done
    done
  fi

  if (( build_only )); then
    exit 0
  fi

  run_matrix
  collect_results
}

main "$@"
