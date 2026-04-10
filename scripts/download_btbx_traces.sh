#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST_DIR="${1:-$ROOT_DIR/dpc3_traces}"
ARCHIVE_PATH="${ARCHIVE_PATH:-$ROOT_DIR/btbx_traces_bundle}"
TRACE_URL="${TRACE_URL:-https://drive.google.com/file/d/1qs8t8-YWc7lLoYbjbH_d3lf1xdoYBznf/view?usp=sharing}"

mkdir -p "$DEST_DIR"

if ! python3 -m gdown --help >/dev/null 2>&1; then
  python3 -m pip install --user gdown
fi

python3 -m gdown --fuzzy "$TRACE_URL" -O "$ARCHIVE_PATH"

if tar -tf "$ARCHIVE_PATH" >/dev/null 2>&1; then
  tar -xf "$ARCHIVE_PATH" -C "$DEST_DIR" --strip-components=1
elif unzip -tq "$ARCHIVE_PATH" >/dev/null 2>&1; then
  unzip -oq "$ARCHIVE_PATH" -d "$DEST_DIR"
else
  echo "Downloaded archive format is not tar or zip: $ARCHIVE_PATH" >&2
  exit 1
fi

echo "Traces extracted under: $DEST_DIR"
