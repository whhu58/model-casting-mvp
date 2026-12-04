#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: bash Scripts/seed-jin-simulator.sh /path/to/JIN.pdf [--replace-profile]" >&2
    exit 1
fi

project_root="$(cd "$(dirname "$0")/.." && pwd)"
pdf_path="$1"
shift
if [[ ! -f "$pdf_path" ]]; then
    echo "找不到 PDF：$pdf_path" >&2
    exit 1
fi
if [[ $# -eq 1 && "$1" != "--replace-profile" ]]; then
    echo "未知选项：$1" >&2
    exit 1
fi

simulator="$(printenv MODELCASTING_SIMULATOR || echo booted)"
app_id="com.whhu58.modelcasting"
container="$(xcrun simctl get_app_container "$simulator" "$app_id" data)"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
xcrun swiftc "$project_root/Casting/Models.swift" "$project_root/Scripts/JinSeed/main.swift" -o "$build_dir/seed"
xcrun simctl terminate "$simulator" "$app_id" 2>/dev/null || true
if "$build_dir/seed" "$pdf_path" "$container/Library/Application Support/ModelCasting/state.json" "$@"; then
    xcrun simctl launch "$simulator" "$app_id"
else
    xcrun simctl launch "$simulator" "$app_id" >/dev/null
    exit 1
fi
