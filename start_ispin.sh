#!/usr/bin/env bash
set -euo pipefail

lab_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
model="${1:-$lab_dir/properties.pml}"

if [[ ! -f "${ISPIN_TCL:-}" ]]; then
    printf 'Укажите путь к ispin.tcl в переменной ISPIN_TCL.\n' >&2
    exit 1
fi
if [[ ! -f "$model" ]]; then
    printf 'Файл модели не найден: %s\n' "$model" >&2
    exit 1
fi

ispin_dir="$(cd -- "$(dirname -- "$ISPIN_TCL")" && pwd -P)"
export ISPIN_TCL="$ispin_dir/$(basename -- "$ISPIN_TCL")"
cd -- "$(dirname -- "$model")"
exec wish "$lab_dir/tools/launch_ispin.tcl" "$(basename -- "$model")"
