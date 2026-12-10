#!/usr/bin/env bash
set -euo pipefail

build_directory=${1:-build-cuda}
serial_executable="${build_directory}/wildfire"
cuda_executable="${build_directory}/wildfire_cuda"

if [[ ! -x "${serial_executable}" || ! -x "${cuda_executable}" ]]; then
    printf 'Error: expected executable files %s and %s.\n' \
        "${serial_executable}" "${cuda_executable}" >&2
    exit 1
fi

temporary_directory=$(mktemp -d)
trap 'rm -rf -- "${temporary_directory}"' EXIT

check_grid() {
    local name=$1
    shift
    "${serial_executable}" "$@" --show-grid > "${temporary_directory}/${name}-serial.txt"
    "${cuda_executable}" "$@" --show-grid > "${temporary_directory}/${name}-cuda.txt"
    diff -u "${temporary_directory}/${name}-serial.txt" \
        "${temporary_directory}/${name}-cuda.txt"
    printf 'PASS %-18s %s --show-grid\n' "${name}" "$*"
}

check_grid zero-steps 5 0
check_grid open-terrain 5 6
check_grid firebreak 5 6 --firebreak
check_grid boundary-129 129 100
