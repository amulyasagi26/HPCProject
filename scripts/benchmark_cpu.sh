#!/usr/bin/env bash

set -euo pipefail

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_directory=$(cd -- "${script_directory}/.." && pwd)
build_directory=${1:-"${source_directory}/build-release"}
results_root=${2:-"${source_directory}/results"}

timestamp=$(date -u +%Y%m%dT%H%M%SZ)
node_name=$(hostname -s)
job_id=${SLURM_JOB_ID:-nojob}
results_directory="${results_root}/${timestamp}-${node_name}-job${job_id}-pid$$"

mkdir -p -- "${results_root}"
if ! mkdir -- "${results_directory}"; then
    printf 'Error: results directory already exists: %s\n' "${results_directory}" >&2
    exit 1
fi

printf 'results_directory=%s\n' "${results_directory}"

{
    printf 'configured_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'source_directory=%s\n' "${source_directory}"
    printf 'build_directory=%s\n' "${build_directory}"
    cmake -S "${source_directory}" -B "${build_directory}" -DCMAKE_BUILD_TYPE=Release
    cmake --build "${build_directory}" --clean-first --verbose
} > "${results_directory}/build.log" 2>&1

cp -- "${build_directory}/CMakeCache.txt" "${results_directory}/CMakeCache.txt"
git -C "${source_directory}" rev-parse HEAD > "${results_directory}/source-revision.txt"
git -C "${source_directory}" status --short >> "${results_directory}/source-revision.txt"

compiler=$(sed -n 's/^CMAKE_CXX_COMPILER:FILEPATH=//p' \
    "${build_directory}/CMakeCache.txt" | head -n 1)
if [[ -z "${compiler}" ]]; then
    compiler=$(sed -n 's/^CMAKE_CXX_COMPILER:STRING=//p' \
        "${build_directory}/CMakeCache.txt" | head -n 1)
fi
{
    printf 'CMAKE_CXX_COMPILER=%s\n' "${compiler}"
    "${compiler}" --version
} > "${results_directory}/compiler.txt" 2>&1

{
    hostname
    uname -a
    if command -v lscpu >/dev/null 2>&1; then
        lscpu
    fi
} > "${results_directory}/node.txt" 2>&1

if command -v module >/dev/null 2>&1; then
    module list > "${results_directory}/modules.txt" 2>&1
else
    printf 'The module command is unavailable.\nLOADEDMODULES=%s\n' \
        "${LOADEDMODULES:-unavailable}" > "${results_directory}/modules.txt"
fi
env | LC_ALL=C sort | sed -n '/^SLURM_/p' > "${results_directory}/allocation.txt"
if [[ ! -s "${results_directory}/allocation.txt" ]]; then
    printf 'No SLURM_ environment variables were set.\n' \
        > "${results_directory}/allocation.txt"
fi

serial_executable="${build_directory}/wildfire"
openmp_executable="${build_directory}/wildfire_omp"
if [[ ! -x "${serial_executable}" || ! -x "${openmp_executable}" ]]; then
    printf 'Error: the Release build did not produce both executables.\n' >&2
    exit 1
fi

raw_results="${results_directory}/raw-results.txt"
printf 'source_revision=%s\n' "$(git -C "${source_directory}" rev-parse HEAD)" \
    > "${raw_results}"
printf 'steps=100 repeats=5\n' >> "${raw_results}"

run_case() {
    local executable_name=$1
    local executable_path=$2
    local thread_count=$3
    local grid_size=$4
    local repetition=$5
    local output_file

    output_file=$(printf '%s-size%s-threads%s-repeat%s.txt' \
        "${executable_name}" "${grid_size}" "${thread_count}" "${repetition}")
    {
        printf 'executable=%s size=%s steps=100 threads=%s repeat=%s\n' \
            "${executable_name}" "${grid_size}" "${thread_count}" "${repetition}"
        if [[ "${executable_name}" == wildfire_omp ]]; then
            OMP_NUM_THREADS="${thread_count}" \
            OMP_DYNAMIC=false \
            OMP_PROC_BIND=close \
            OMP_PLACES=cores \
                "${executable_path}" "${grid_size}" 100 --time
        else
            "${executable_path}" "${grid_size}" 100 --time
        fi
    } > "${results_directory}/${output_file}" 2>&1
    cat -- "${results_directory}/${output_file}" >> "${raw_results}"
}

for grid_size in 512 1024 2048 4096; do
    for repetition in 1 2 3 4 5; do
        run_case wildfire "${serial_executable}" 1 "${grid_size}" "${repetition}"
        for thread_count in 1 2 4 8 16; do
            run_case wildfire_omp "${openmp_executable}" "${thread_count}" \
                "${grid_size}" "${repetition}"
        done
    done
done

printf 'completed_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    > "${results_directory}/completed.txt"
printf 'Benchmark complete: %s\n' "${results_directory}"
