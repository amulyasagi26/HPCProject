#!/usr/bin/env bash

set -euo pipefail

required_cpus=64
grid_sizes=(512 1024 2048 4096)
thread_counts=(1 2 4 8 16 32 64)
repetitions=5
steps=100

if [[ -n "${SLURM_JOB_ID:-}" ]]; then
    allocated_cpus=${SLURM_CPUS_PER_TASK:-}
    if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]]; then
        printf '%s\n' \
            'Error: SLURM_CPUS_PER_TASK is not set to a CPU count.' \
            'Run the script through srun with --cpus-per-task 64.' >&2
        exit 1
    fi
    if (( allocated_cpus < required_cpus )); then
        printf 'Error: this benchmark requires at least %d CPUs per task; the Slurm step provides %d.\n' \
            "${required_cpus}" "${allocated_cpus}" >&2
        exit 1
    fi
else
    if command -v nproc >/dev/null 2>&1; then
        allocated_cpus=$(nproc)
    else
        allocated_cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
    fi
    if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]] || \
       (( allocated_cpus < required_cpus )); then
        printf 'Error: this benchmark requires at least %d available CPUs and will not oversubscribe them.\n' \
            "${required_cpus}" >&2
        exit 1
    fi
fi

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
printf 'steps=%s repeats=%s thread_counts=%s\n' \
    "${steps}" "${repetitions}" "${thread_counts[*]}" >> "${raw_results}"

run_openmp() {
    local thread_count=$1
    shift
    OMP_NUM_THREADS="${thread_count}" \
    OMP_DYNAMIC=false \
    OMP_PROC_BIND=close \
    OMP_PLACES=cores \
        "${openmp_executable}" "$@"
}

correctness_directory="${results_directory}/correctness"
mkdir -- "${correctness_directory}"
correctness_log="${correctness_directory}/checks.txt"

check_grid() {
    local case_name=$1
    shift
    local serial_output="${correctness_directory}/${case_name}-serial.txt"
    local openmp_output="${correctness_directory}/${case_name}-openmp.txt"
    local difference="${correctness_directory}/${case_name}.diff"

    "${serial_executable}" "$@" --show-grid > "${serial_output}"
    run_openmp "${required_cpus}" "$@" --show-grid > "${openmp_output}"
    if ! diff -u "${serial_output}" "${openmp_output}" > "${difference}"; then
        printf 'Error: serial and OpenMP grids differ for correctness case %s.\n' \
            "${case_name}" >&2
        cat -- "${difference}" >&2
        exit 1
    fi
    printf 'PASS case=%s arguments=%s --show-grid openmp_threads=%d\n' \
        "${case_name}" "$*" "${required_cpus}" >> "${correctness_log}"
}

# Correctness checks are deliberately outside the timed benchmark runs.
check_grid open-grid 5 2
check_grid firebreak 5 6 --firebreak

timings_csv="${results_directory}/timings.csv"
printf 'executable,size,steps,threads,repeat,elapsed_seconds\n' > "${timings_csv}"

run_case() {
    local executable_name=$1
    local executable_path=$2
    local thread_count=$3
    local grid_size=$4
    local repetition=$5
    local output_file
    local elapsed_seconds

    output_file=$(printf '%s-size%s-threads%s-repeat%s.txt' \
        "${executable_name}" "${grid_size}" "${thread_count}" "${repetition}")
    {
        printf 'executable=%s size=%s steps=%s threads=%s repeat=%s\n' \
            "${executable_name}" "${grid_size}" "${steps}" \
            "${thread_count}" "${repetition}"
        if [[ "${executable_name}" == wildfire_omp ]]; then
            run_openmp "${thread_count}" "${grid_size}" "${steps}" --time
        else
            "${executable_path}" "${grid_size}" "${steps}" --time
        fi
    } > "${results_directory}/${output_file}" 2>&1
    cat -- "${results_directory}/${output_file}" >> "${raw_results}"

    elapsed_seconds=$(sed -n 's/^elapsed_seconds=//p' \
        "${results_directory}/${output_file}")
    if [[ ! "${elapsed_seconds}" =~ ^[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$ ]]; then
        printf 'Error: missing or invalid elapsed time in %s.\n' "${output_file}" >&2
        exit 1
    fi
    printf '%s,%s,%s,%s,%s,%s\n' \
        "${executable_name}" "${grid_size}" "${steps}" "${thread_count}" \
        "${repetition}" "${elapsed_seconds}" >> "${timings_csv}"
}

for grid_size in "${grid_sizes[@]}"; do
    for (( repetition = 1; repetition <= repetitions; ++repetition )); do
        run_case wildfire "${serial_executable}" 1 "${grid_size}" "${repetition}"
        for thread_count in "${thread_counts[@]}"; do
            run_case wildfire_omp "${openmp_executable}" "${thread_count}" \
                "${grid_size}" "${repetition}"
        done
    done
done

average_for() {
    local executable_name=$1
    local grid_size=$2
    local thread_count=$3

    LC_ALL=C awk -F, \
        -v executable="${executable_name}" \
        -v size="${grid_size}" \
        -v threads="${thread_count}" \
        -v expected="${repetitions}" '
            NR > 1 && $1 == executable && $2 == size && $4 == threads {
                total += $6
                count += 1
            }
            END {
                if (count != expected) {
                    exit 1
                }
                printf "%.9g", total / count
            }
        ' "${timings_csv}"
}

averages_csv="${results_directory}/averages.csv"
printf 'executable,size,steps,threads,repetitions,average_seconds,speedup_vs_serial\n' \
    > "${averages_csv}"
for grid_size in "${grid_sizes[@]}"; do
    serial_average=$(average_for wildfire "${grid_size}" 1)
    printf 'wildfire,%s,%s,1,%s,%s,1\n' \
        "${grid_size}" "${steps}" "${repetitions}" "${serial_average}" \
        >> "${averages_csv}"
    for thread_count in "${thread_counts[@]}"; do
        openmp_average=$(average_for wildfire_omp "${grid_size}" "${thread_count}")
        speedup=$(LC_ALL=C awk -v serial="${serial_average}" \
            -v openmp="${openmp_average}" 'BEGIN { printf "%.9g", serial / openmp }')
        printf 'wildfire_omp,%s,%s,%s,%s,%s,%s\n' \
            "${grid_size}" "${steps}" "${thread_count}" "${repetitions}" \
            "${openmp_average}" "${speedup}" >> "${averages_csv}"
    done
done

printf 'completed_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    > "${results_directory}/completed.txt"
printf 'Benchmark complete: %s\n' "${results_directory}"
