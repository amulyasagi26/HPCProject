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
    local block_size=${2:-}
    shift 2
    local simulation_arguments=("$@")
    local cuda_arguments=("${simulation_arguments[@]}" --show-grid)

    if [[ -n "${block_size}" ]]; then
        if [[ "${block_size}" != 128 && "${block_size}" != 256 && "${block_size}" != 512 ]]; then
            printf 'Error: invalid validation block size: %s\n' "${block_size}" >&2
            exit 1
        fi
        cuda_arguments+=(--block-size "${block_size}")
    fi

    "${serial_executable}" "${simulation_arguments[@]}" --show-grid > "${temporary_directory}/${name}-serial.txt"
    "${cuda_executable}" "${cuda_arguments[@]}" > "${temporary_directory}/${name}-cuda.txt"
    diff -u "${temporary_directory}/${name}-serial.txt" \
        "${temporary_directory}/${name}-cuda.txt"
    printf 'PASS %-18s %s --show-grid\n' "${name}" "$*"
}

for block_size in 128 256 512; do
    check_grid "zero-steps-${block_size}" "${block_size}" 5 0
    check_grid "open-terrain-${block_size}" "${block_size}" 5 6
    check_grid "firebreak-${block_size}" "${block_size}" 5 6 --firebreak
    check_grid "boundary-129-${block_size}" "${block_size}" 129 100
done

# Backward-compatible default (256) check.
check_grid zero-steps-default "" 5 0
check_grid boundary-129-default "" 129 100
