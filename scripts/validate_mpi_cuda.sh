#!/usr/bin/env bash
set -euo pipefail

build_directory=${1:-build-mpi-cuda}
serial_executable="${build_directory}/wildfire"
mpi_cuda_executable="${build_directory}/wildfire_mpi_cuda"

if [[ ! -x "${serial_executable}" || ! -x "${mpi_cuda_executable}" ]]; then
    printf 'Error: expected serial and MPI+CUDA executables in %s\n' "${build_directory}" >&2
    exit 1
fi
if ! command -v mpirun >/dev/null 2>&1 && ! command -v srun >/dev/null 2>&1; then
    printf 'Error: neither mpirun nor srun is available; MPI runtime validation is unavailable locally.\n' >&2
    exit 1
fi

temporary_directory=$(mktemp -d)
trap 'rm -rf -- "${temporary_directory}"' EXIT
mpiexec=${MPIEXEC:-}
if [[ -z "${mpiexec}" ]]; then
    if command -v mpirun >/dev/null 2>&1; then mpiexec=mpirun
    else mpiexec=srun
    fi
fi

run_mpi_cuda() {
    local ranks=$1; shift
    if [[ "${mpiexec}" == srun ]]; then
        local nodes=1
        if (( ranks > 4)); then nodes=2; fi
        local ntasks_per_node="${ranks}"
        if (( nodes == 2)); then ntasks_per_node=4; fi
        srun --nodes="${nodes}" --ntasks="${ranks}" --ntasks-per-node="${ntasks_per_node}" --gpus-per-task=1 --cpu-bind=cores \
            "$mpi_cuda_executable" "$@"
    else
        mpirun -np "${ranks}" "$mpi_cuda_executable" "$@"
    fi
}

printf 'MPI+CUDA runtime validation requires Perlmutter GPUs and a supported MPI launcher.\n'
for ranks in 1 2 4; do
  for spec in '5 0' '5 1' '5 6'; do
    read -r size steps <<< "${spec}"
    serial_output="${temporary_directory}/square-${ranks}-${size}-${steps}-serial.txt"
    mpi_output="${temporary_directory}/square-${ranks}-${size}-${steps}-mpi.txt"
    "${serial_executable}" "$size" "$steps" --show-grid > "${serial_output}"
    run_mpi_cuda "$ranks" "$size" "$size" "$steps" --show-grid > "${mpi_output}"
    diff -u <(tail -n "${size}" "${serial_output}") \
            <(tail -n "${size}" "${mpi_output}")
    printf 'PASS square ranks=%d size=%dx%d steps=%d\n' "$ranks" "$size" "$size" "$steps"
  done
done

for spec in '16 0' '16 1' '16 6'; do
  read -r size steps <<< "${spec}"
  serial_output="${temporary_directory}/square-8-${size}-${steps}-serial.txt"
  mpi_output="${temporary_directory}/square-8-${size}-${steps}-mpi.txt"
  "${serial_executable}" "$size" "$steps" --show-grid > "${serial_output}"
  run_mpi_cuda 8 "$size" "$size" "$steps" --show-grid > "${mpi_output}"
  diff -u <(tail -n "${size}" "${serial_output}") <(tail -n "${size}" "${mpi_output}")
  printf 'PASS square ranks=8 size=%dx%d steps=%d\n' "$size" "$size" "$steps"
done

reference_check() {
  local rows=$1 columns=$2 steps=$3 file=$4 firebreak=$5
  python3 - "$rows" "$columns" "$steps" "$file" "$firebreak" <<'PY'
import sys
rows, columns, steps = map(int, sys.argv[1:4])
path, firebreak = sys.argv[4], sys.argv[5] == 'yes'
grid = [['.' for _ in range(columns)] for _ in range(rows)]
grid[rows//2][columns//2] = 'F'
if firebreak:
    wall = columns//2 + 1
    for r in range(rows): grid[r][wall] = '#'
for _ in range(steps):
    nxt = [row[:] for row in grid]
    for r in range(rows):
        for c in range(columns):
            if grid[r][c] == 'F': nxt[r][c] = 'x'
            elif grid[r][c] == '.':
                if ((r>0 and grid[r-1][c]=='F') or (r+1<rows and grid[r+1][c]=='F') or
                    (c>0 and grid[r][c-1]=='F') or (c+1<columns and grid[r][c+1]=='F')):
                    nxt[r][c] = 'F'
    grid = nxt
lines = open(path).read().splitlines()
actual = lines[-rows:]
if len(actual) != rows:
    raise SystemExit('missing complete rectangular grid')
expected = [''.join(row) for row in grid]
if actual != expected:
    raise SystemExit('rectangular grid mismatch')
PY
}

for ranks in 1 2 4; do
  for spec in '7 5 0' '7 5 1' '7 5 6'; do
    read -r rows columns steps <<< "${spec}"
    mpi_output="${temporary_directory}/rect-${ranks}-${rows}x${columns}-${steps}.txt"
    run_mpi_cuda "$ranks" "$rows" "$columns" "$steps" --show-grid > "${mpi_output}"
    reference_check "$rows" "$columns" "$steps" "$mpi_output" no
    printf 'PASS rectangular ranks=%d size=%dx%d steps=%d independent-reference\n' "$ranks" "$rows" "$columns" "$steps"
  done
  for steps in 0 1 6; do
    mpi_output="${temporary_directory}/firebreak-${ranks}-${steps}.txt"
    run_mpi_cuda "$ranks" 7 5 "$steps" --firebreak --show-grid > "${mpi_output}"
    reference_check 7 5 "$steps" "$mpi_output" yes
    printf 'PASS firebreak ranks=%d size=7x5 steps=%d independent-reference\n' "$ranks" "$steps"
  done
done

for spec in '16 5 0' '16 5 1' '16 5 6'; do
  read -r rows columns steps <<< "${spec}"
  mpi_output="${temporary_directory}/rect-8-${rows}x${columns}-${steps}.txt"
  run_mpi_cuda 8 "$rows" "$columns" "$steps" --show-grid > "${mpi_output}"
  reference_check "$rows" "$columns" "$steps" "$mpi_output" no
  printf 'PASS rectangular ranks=8 size=%dx%d steps=%d independent-reference\n' "$rows" "$columns" "$steps"
done
for steps in 0 1 6; do
  mpi_output="${temporary_directory}/firebreak-8-${steps}.txt"
  run_mpi_cuda 8 16 5 "$steps" --firebreak --show-grid > "${mpi_output}"
  reference_check 16 5 "$steps" "$mpi_output" yes
  printf 'PASS firebreak ranks=8 size=16x5 steps=%d independent-reference\n' "$steps"
done
