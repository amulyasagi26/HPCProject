#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf '%s\n' \
        'Usage: validate_mpi_cuda.sh [--ranks 1,2,4[,8]] [BUILD_DIRECTORY]' \
        '  --ranks  Validate only the requested rank counts (default: 1,2,4).'
}

ranks_requested=1,2,4
positionals=()
while (( $# )); do
    case "$1" in
        --ranks)
            shift
            [[ $# -gt 0 ]] || { printf 'Error: --ranks requires a value.\n' >&2; exit 2; }
            ranks_requested=$1
            ;;
        --help|-h) usage; exit 0 ;;
        -*) printf 'Error: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
        *) positionals+=("$1") ;;
    esac
    shift
done
if (( ${#positionals[@]} > 1 )); then usage >&2; exit 2; fi

[[ -n "${ranks_requested}" && "${ranks_requested}" != ,* && "${ranks_requested}" != *, &&
   "${ranks_requested}" != *,,* ]] || {
    printf 'Error: malformed --ranks list: %s\n' "${ranks_requested}" >&2
    exit 2
}
IFS=',' read -r -a rank_counts <<< "${ranks_requested}"
seen_ranks=' '
for rank_count in "${rank_counts[@]}"; do
    case "${rank_count}" in
        1|2|4|8) ;;
        *) printf 'Error: unsupported rank count %s; expected 1, 2, 4, or 8.\n' \
               "${rank_count}" >&2; exit 2 ;;
    esac
    if [[ "${seen_ranks}" == *" ${rank_count} "* ]]; then
        printf 'Error: duplicate rank count %s.\n' "${rank_count}" >&2
        exit 2
    fi
    seen_ranks="${seen_ranks}${rank_count} "
done

build_directory=${positionals[0]:-build-mpi-cuda}
serial_executable="${build_directory}/wildfire"
mpi_cuda_executable="${build_directory}/wildfire_mpi_cuda"

if [[ ! -x "${serial_executable}" || ! -x "${mpi_cuda_executable}" ]]; then
    printf 'Error: expected serial and MPI+CUDA executables in %s\n' "${build_directory}" >&2
    exit 1
fi

launcher=
if [[ -n "${SLURM_JOB_ID:-}" ]] && command -v srun >/dev/null 2>&1; then
    launcher=srun
elif [[ -n "${MPIEXEC:-}" ]]; then
    launcher=${MPIEXEC}
elif command -v mpirun >/dev/null 2>&1; then
    launcher=mpirun
elif command -v srun >/dev/null 2>&1; then
    launcher=srun
else
    printf 'Error: neither srun nor mpirun is available; MPI runtime validation is unavailable.\n' >&2
    exit 1
fi

temporary_directory=$(mktemp -d)
trap 'rm -rf -- "${temporary_directory}"' EXIT

run_mpi_cuda() {
    local ranks=$1
    shift
    if [[ "${launcher}" == srun || "${launcher##*/}" == srun ]]; then
        local nodes=1
        local tasks_per_node=${ranks}
        if (( ranks > 4 )); then
            nodes=2
            tasks_per_node=4
        fi
        "${launcher}" --nodes="${nodes}" --ntasks="${ranks}" \
            --ntasks-per-node="${tasks_per_node}" --gpus-per-task=1 \
            --cpu-bind=cores "${mpi_cuda_executable}" "$@"
    else
        "${launcher}" -np "${ranks}" "${mpi_cuda_executable}" "$@"
    fi
}

extract_grid() {
    local rows=$1 columns=$2 source=$3 target=$4
    python3 - "${rows}" "${columns}" "${source}" "${target}" <<'PY'
import re
import sys

rows, columns = map(int, sys.argv[1:3])
source, target = sys.argv[3:5]
pattern = re.compile(rf"[.Fx#]{{{columns}}}")
with open(source, encoding="utf-8") as stream:
    grid = [line.rstrip("\n") for line in stream if pattern.fullmatch(line.rstrip("\n"))]
if len(grid) != rows:
    raise SystemExit(
        f"expected exactly {rows} grid rows of width {columns}, found {len(grid)} in {source}"
    )
with open(target, "w", encoding="utf-8") as stream:
    stream.write("\n".join(grid) + "\n")
PY
}

reference_grid() {
    local rows=$1 columns=$2 steps=$3 target=$4 firebreak=$5
    python3 - "${rows}" "${columns}" "${steps}" "${target}" "${firebreak}" <<'PY'
import sys

rows, columns, steps = map(int, sys.argv[1:4])
target, firebreak = sys.argv[4], sys.argv[5] == "yes"
grid = [["." for _ in range(columns)] for _ in range(rows)]
grid[rows // 2][columns // 2] = "F"
if firebreak:
    wall = columns // 2 + 1
    for row in range(rows):
        grid[row][wall] = "#"
for _ in range(steps):
    following = [row[:] for row in grid]
    for row in range(rows):
        for column in range(columns):
            if grid[row][column] == "F":
                following[row][column] = "x"
            elif grid[row][column] == "." and (
                (row > 0 and grid[row - 1][column] == "F")
                or (row + 1 < rows and grid[row + 1][column] == "F")
                or (column > 0 and grid[row][column - 1] == "F")
                or (column + 1 < columns and grid[row][column + 1] == "F")
            ):
                following[row][column] = "F"
    grid = following
with open(target, "w", encoding="utf-8") as stream:
    stream.write("\n".join("".join(row) for row in grid) + "\n")
PY
}

printf 'MPI+CUDA runtime validation requires Perlmutter GPUs and a supported MPI launcher.\n'
printf 'requested_ranks=%s launcher=%s\n' "${ranks_requested}" "${launcher}"
for ranks in "${rank_counts[@]}"; do
    square_size=5
    rectangular_rows=7
    if (( ranks == 8 )); then
        square_size=16
        rectangular_rows=16
    fi

    for steps in 0 1 6; do
        serial_output="${temporary_directory}/square-${ranks}-${steps}-serial.txt"
        mpi_output="${temporary_directory}/square-${ranks}-${steps}-mpi.txt"
        serial_grid="${temporary_directory}/square-${ranks}-${steps}-serial.grid"
        mpi_grid="${temporary_directory}/square-${ranks}-${steps}-mpi.grid"
        "${serial_executable}" "${square_size}" "${steps}" --show-grid > "${serial_output}"
        run_mpi_cuda "${ranks}" "${square_size}" "${square_size}" "${steps}" \
            --show-grid > "${mpi_output}"
        extract_grid "${square_size}" "${square_size}" "${serial_output}" "${serial_grid}"
        extract_grid "${square_size}" "${square_size}" "${mpi_output}" "${mpi_grid}"
        diff -u "${serial_grid}" "${mpi_grid}"
        printf 'PASS square ranks=%d size=%dx%d steps=%d\n' \
            "${ranks}" "${square_size}" "${square_size}" "${steps}"
    done

    for steps in 0 1 6; do
        for firebreak in no yes; do
            mpi_output="${temporary_directory}/${firebreak}-${ranks}-${steps}-mpi.txt"
            mpi_grid="${temporary_directory}/${firebreak}-${ranks}-${steps}-mpi.grid"
            expected_grid="${temporary_directory}/${firebreak}-${ranks}-${steps}-expected.grid"
            if [[ "${firebreak}" == yes ]]; then
                run_mpi_cuda "${ranks}" "${rectangular_rows}" 5 "${steps}" \
                    --firebreak --show-grid > "${mpi_output}"
            else
                run_mpi_cuda "${ranks}" "${rectangular_rows}" 5 "${steps}" \
                    --show-grid > "${mpi_output}"
            fi
            extract_grid "${rectangular_rows}" 5 "${mpi_output}" "${mpi_grid}"
            reference_grid "${rectangular_rows}" 5 "${steps}" "${expected_grid}" "${firebreak}"
            diff -u "${expected_grid}" "${mpi_grid}"
            printf 'PASS rectangular ranks=%d size=%dx5 steps=%d firebreak=%s\n' \
                "${ranks}" "${rectangular_rows}" "${steps}" "${firebreak}"
        done
    done
done
