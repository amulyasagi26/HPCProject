#!/usr/bin/env bash

set -euo pipefail

maximum_threads=64
required_logical_cpus=128
grid_sizes=(512 1024 2048 4096)
thread_counts=(1 2 4 8 16 32 64)
repetitions=5
steps=100

if [[ -n "${SLURM_JOB_ID:-}" ]]; then
    allocated_cpus=${SLURM_CPUS_PER_TASK:-}
    if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]]; then
        printf '%s\n' \
            'Error: SLURM_CPUS_PER_TASK is not set to a CPU count.' \
            'Run the script through srun with --cpus-per-task 128.' >&2
        exit 1
    fi
    if (( allocated_cpus < required_logical_cpus )); then
        printf 'Error: this benchmark requires at least %d logical CPUs per task; the Slurm step provides %d.\n' \
            "${required_logical_cpus}" "${allocated_cpus}" >&2
        exit 1
    fi
else
    if command -v nproc >/dev/null 2>&1; then
        allocated_cpus=$(nproc)
    else
        allocated_cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
    fi
    if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]] || \
       (( allocated_cpus < required_logical_cpus )); then
        printf 'Error: this benchmark requires at least %d available logical CPUs and will not oversubscribe them.\n' \
            "${required_logical_cpus}" >&2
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
        printf '\nLogical CPU to physical core mapping:\n'
        if ! lscpu --extended=CPU,CORE,SOCKET,NODE,ONLINE; then
            printf 'The per-CPU lscpu mapping is unavailable.\n'
        fi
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

{
    printf 'OMP_DYNAMIC=false\n'
    printf 'OMP_PROC_BIND=close\n'
    printf 'OMP_PLACES=cores\n'
    printf 'requested_thread_counts=%s\n' "${thread_counts[*]}"
    printf '%s\n' \
        'Placement probes run outside the timed update loop with the same OpenMP settings.' \
        'A place is a physical core because OMP_PLACES=cores; logical processor IDs map through node.txt.'
} > "${results_directory}/threading.txt"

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
    run_openmp "${maximum_threads}" "$@" --show-grid > "${openmp_output}"
    if ! diff -u "${serial_output}" "${openmp_output}" > "${difference}"; then
        printf 'Error: serial and OpenMP grids differ for correctness case %s.\n' \
            "${case_name}" >&2
        cat -- "${difference}" >&2
        exit 1
    fi
    printf 'PASS case=%s arguments=%s --show-grid openmp_threads=%d\n' \
        "${case_name}" "$*" "${maximum_threads}" >> "${correctness_log}"
}

# Correctness checks are deliberately outside the timed benchmark runs.
check_grid open-grid 5 2
check_grid firebreak 5 6 --firebreak
check_grid open-grid-129 129 100

thread_teams_csv="${results_directory}/thread-teams.csv"
thread_placement_csv="${results_directory}/thread-placement.csv"
printf '%s\n' \
    'requested_threads,actual_threads,openmp_num_places,unique_core_places,omp_dynamic,omp_proc_bind,omp_places' \
    > "${thread_teams_csv}"
printf 'requested_threads,actual_threads,thread,core_place,logical_processors\n' \
    > "${thread_placement_csv}"

for thread_count in "${thread_counts[@]}"; do
    placement_output="${results_directory}/thread-placement-threads${thread_count}.txt"
    {
        printf 'requested_threads=%s\n' "${thread_count}"
        printf 'command=OMP_NUM_THREADS=%q OMP_DYNAMIC=false OMP_PROC_BIND=close OMP_PLACES=cores %q 1 0 --thread-info\n' \
            "${thread_count}" "${openmp_executable}"
        run_openmp "${thread_count}" 1 0 --thread-info
    } > "${placement_output}" 2>&1

    actual_threads=$(LC_ALL=C awk -F= '
        $1 == "openmp_team_size" {
            value = $2
            count += 1
        }
        END {
            if (count != 1 || value !~ /^[0-9]+$/) {
                exit 1
            }
            print value
        }
    ' "${placement_output}")
    number_of_places=$(LC_ALL=C awk -F= '
        $1 == "openmp_num_places" {
            value = $2
            count += 1
        }
        END {
            if (count != 1 || value !~ /^[0-9]+$/) {
                exit 1
            }
            print value
        }
    ' "${placement_output}")
    dynamic_threads=$(LC_ALL=C awk -F= '
        $1 == "openmp_dynamic" {
            value = $2
            count += 1
        }
        END {
            if (count != 1 || value !~ /^[01]$/) {
                exit 1
            }
            print value
        }
    ' "${placement_output}")
    placement_rows=$(LC_ALL=C awk '
        /^openmp_thread=/ { count += 1 }
        END { print count + 0 }
    ' "${placement_output}")
    unique_core_places=$(LC_ALL=C awk '
        /^openmp_thread=/ {
            split($2, field, "=")
            if (field[2] ~ /^[0-9]+$/) {
                places[field[2]] = 1
            }
        }
        END {
            for (place in places) {
                count += 1
            }
            print count + 0
        }
    ' "${placement_output}")

    if (( actual_threads != thread_count )); then
        printf 'Error: requested %d OpenMP threads, but the runtime created %d. See %s.\n' \
            "${thread_count}" "${actual_threads}" "${placement_output}" >&2
        exit 1
    fi
    if (( placement_rows != actual_threads )); then
        printf 'Error: expected %d placement records, but found %d in %s.\n' \
            "${actual_threads}" "${placement_rows}" "${placement_output}" >&2
        exit 1
    fi
    if (( dynamic_threads != 0 )); then
        printf 'Error: the OpenMP runtime did not honor OMP_DYNAMIC=false. See %s.\n' \
            "${placement_output}" >&2
        exit 1
    fi
    if [[ -n "${SLURM_JOB_ID:-}" ]] && \
       (( unique_core_places != actual_threads )); then
        printf 'Error: %d OpenMP threads occupied only %d distinct core places. See %s.\n' \
            "${actual_threads}" "${unique_core_places}" "${placement_output}" >&2
        exit 1
    fi

    printf '%s,%s,%s,%s,%s,close,cores\n' \
        "${thread_count}" "${actual_threads}" "${number_of_places}" \
        "${unique_core_places}" "${dynamic_threads}" >> "${thread_teams_csv}"
    LC_ALL=C awk -v requested="${thread_count}" -v actual="${actual_threads}" '
        /^openmp_thread=/ {
            split($1, thread, "=")
            split($2, place, "=")
            split($3, processors, "=")
            printf "%s,%s,%s,%s,%s\n", requested, actual,
                   thread[2], place[2], processors[2]
        }
    ' "${placement_output}" >> "${thread_placement_csv}"
done

actual_threads_for() {
    local requested_threads=$1

    LC_ALL=C awk -F, -v requested="${requested_threads}" '
        NR > 1 && $1 == requested {
            value = $2
            count += 1
        }
        END {
            if (count != 1) {
                exit 1
            }
            print value
        }
    ' "${thread_teams_csv}"
}

timings_csv="${results_directory}/timings.csv"
printf 'executable,size,steps,requested_threads,actual_threads,repeat,elapsed_seconds\n' \
    > "${timings_csv}"

run_case() {
    local executable_name=$1
    local executable_path=$2
    local thread_count=$3
    local actual_thread_count=$4
    local grid_size=$5
    local repetition=$6
    local output_file
    local elapsed_seconds
    local run_actual_threads

    output_file=$(printf '%s-size%s-threads%s-repeat%s.txt' \
        "${executable_name}" "${grid_size}" "${thread_count}" "${repetition}")
    {
        printf 'executable=%s size=%s steps=%s requested_threads=%s preflight_threads=%s repeat=%s\n' \
            "${executable_name}" "${grid_size}" "${steps}" \
            "${thread_count}" "${actual_thread_count}" "${repetition}"
        if [[ "${executable_name}" == wildfire_omp ]]; then
            printf 'command=OMP_NUM_THREADS=%q OMP_DYNAMIC=false OMP_PROC_BIND=close OMP_PLACES=cores %q %q %q --time --thread-info\n' \
                "${thread_count}" "${executable_path}" "${grid_size}" "${steps}"
            run_openmp "${thread_count}" "${grid_size}" "${steps}" \
                --time --thread-info
        else
            printf 'command=%q %q %q --time\n' \
                "${executable_path}" "${grid_size}" "${steps}"
            "${executable_path}" "${grid_size}" "${steps}" --time
        fi
    } > "${results_directory}/${output_file}" 2>&1
    elapsed_seconds=$(sed -n 's/^elapsed_seconds=//p' \
        "${results_directory}/${output_file}")
    if [[ ! "${elapsed_seconds}" =~ ^[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$ ]]; then
        printf 'Error: missing or invalid elapsed time in %s.\n' "${output_file}" >&2
        exit 1
    fi
    if [[ "${executable_name}" == wildfire_omp ]]; then
        run_actual_threads=$(LC_ALL=C awk -F= '
            $1 == "openmp_team_size" {
                value = $2
                count += 1
            }
            END {
                if (count != 1 || value !~ /^[0-9]+$/) {
                    exit 1
                }
                print value
            }
        ' "${results_directory}/${output_file}")
        if (( run_actual_threads != actual_thread_count )); then
            printf 'Error: preflight observed %d threads, but timed process observed %d in %s.\n' \
                "${actual_thread_count}" "${run_actual_threads}" "${output_file}" >&2
            exit 1
        fi
    else
        run_actual_threads=1
    fi
    printf 'observed_actual_threads=%s\n' "${run_actual_threads}" \
        >> "${results_directory}/${output_file}"
    cat -- "${results_directory}/${output_file}" >> "${raw_results}"

    printf '%s,%s,%s,%s,%s,%s,%s\n' \
        "${executable_name}" "${grid_size}" "${steps}" "${thread_count}" \
        "${run_actual_threads}" "${repetition}" "${elapsed_seconds}" \
        >> "${timings_csv}"
}

for grid_size in "${grid_sizes[@]}"; do
    for (( repetition = 1; repetition <= repetitions; ++repetition )); do
        run_case wildfire "${serial_executable}" 1 1 "${grid_size}" "${repetition}"
        for thread_count in "${thread_counts[@]}"; do
            actual_thread_count=$(actual_threads_for "${thread_count}")
            run_case wildfire_omp "${openmp_executable}" "${thread_count}" \
                "${actual_thread_count}" "${grid_size}" "${repetition}"
        done
    done
done

statistics_for() {
    local executable_name=$1
    local grid_size=$2
    local thread_count=$3

    LC_ALL=C awk -F, \
        -v executable="${executable_name}" \
        -v size="${grid_size}" \
        -v threads="${thread_count}" \
        -v expected="${repetitions}" '
            NR > 1 && $1 == executable && $2 == size && $4 == threads {
                count += 1
                value = $7 + 0
                delta = value - mean
                mean += delta / count
                sum_squared_deviations += delta * (value - mean)
            }
            END {
                if (count != expected || count < 2) {
                    exit 1
                }
                printf "%.9g,%.9g", mean,
                       sqrt(sum_squared_deviations / (count - 1))
            }
        ' "${timings_csv}"
}

averages_csv="${results_directory}/averages.csv"
printf '%s\n' \
    'executable,size,steps,requested_threads,actual_threads,repetitions,average_seconds,sample_stddev_seconds,speedup_vs_serial' \
    > "${averages_csv}"
for grid_size in "${grid_sizes[@]}"; do
    serial_statistics=$(statistics_for wildfire "${grid_size}" 1)
    serial_average=${serial_statistics%%,*}
    serial_stddev=${serial_statistics#*,}
    printf 'wildfire,%s,%s,1,1,%s,%s,%s,1\n' \
        "${grid_size}" "${steps}" "${repetitions}" "${serial_average}" \
        "${serial_stddev}" \
        >> "${averages_csv}"
    for thread_count in "${thread_counts[@]}"; do
        actual_thread_count=$(actual_threads_for "${thread_count}")
        openmp_statistics=$(statistics_for wildfire_omp "${grid_size}" "${thread_count}")
        openmp_average=${openmp_statistics%%,*}
        openmp_stddev=${openmp_statistics#*,}
        speedup=$(LC_ALL=C awk -v serial="${serial_average}" \
            -v openmp="${openmp_average}" 'BEGIN { printf "%.9g", serial / openmp }')
        printf 'wildfire_omp,%s,%s,%s,%s,%s,%s,%s,%s\n' \
            "${grid_size}" "${steps}" "${thread_count}" \
            "${actual_thread_count}" "${repetitions}" "${openmp_average}" \
            "${openmp_stddev}" "${speedup}" >> "${averages_csv}"
    done
done

printf 'completed_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    > "${results_directory}/completed.txt"
printf 'Benchmark complete: %s\n' "${results_directory}"
