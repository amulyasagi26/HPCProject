#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf '%s\n' \
        'Usage: benchmark_cpu.sh [--quick] [--cpu-time] [BUILD_DIRECTORY [RESULTS_ROOT]]' \
        '  --quick     Small grids, two repeats, and 1-4 threads for local checks.' \
        '  --cpu-time  Record process CPU time and its ratio to wall time.'
}

quick_mode=false
cpu_time_diagnostic=false
positionals=()
while (( $# )); do
    case "$1" in
        --quick) quick_mode=true ;;
        --cpu-time) cpu_time_diagnostic=true ;;
        --help|-h) usage; exit 0 ;;
        --) shift; while (( $# )); do positionals+=("$1"); shift; done; break ;;
        -*) printf 'Error: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
        *) positionals+=("$1") ;;
    esac
    shift
done
if (( ${#positionals[@]} > 2 )); then
    printf 'Error: expected at most BUILD_DIRECTORY and RESULTS_ROOT.\n' >&2
    usage >&2
    exit 2
fi

# Production settings from the measurement brief; quick mode does not modify them.
benchmark_mode=full
maximum_threads=64
required_logical_cpus=128
grid_sizes=(512 1024 2048 4096)
thread_counts=(1 2 4 8 16 32 64)
repetitions=5
steps=100
if [[ "${quick_mode}" == true ]]; then
    benchmark_mode=quick
    maximum_threads=4
    required_logical_cpus=4
    grid_sizes=(32 129)
    thread_counts=(1 2 4)
    repetitions=2
    steps=10
fi

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_directory=$(cd -- "${script_directory}/.." && pwd)
build_directory=${positionals[0]:-"${source_directory}/build-release"}
results_root=${positionals[1]:-"${source_directory}/results"}
timestamp=$(date -u +%Y%m%dT%H%M%SZ)
node_name=$(hostname -s)
job_id=${SLURM_JOB_ID:-nojob}
results_directory="${results_root}/${timestamp}-${node_name}-job${job_id}-pid$$-${benchmark_mode}"
mkdir -p -- "${results_root}"
if ! mkdir -- "${results_directory}"; then
    printf 'Error: results directory already exists: %s\n' "${results_directory}" >&2
    exit 1
fi
printf 'results_directory=%s\n' "${results_directory}"

hardware_log="${results_directory}/hardware-check.log"
check_hardware() {
    printf 'benchmark_mode=%s\nrequired_logical_cpus=%s\n' \
        "${benchmark_mode}" "${required_logical_cpus}"
    if [[ -n "${SLURM_JOB_ID:-}" ]]; then
        allocated_cpus=${SLURM_CPUS_PER_TASK:-}
        printf 'source=SLURM_CPUS_PER_TASK\nvalue=%s\n' "${allocated_cpus:-unset}"
        if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]]; then
            printf 'Reason: SLURM_CPUS_PER_TASK is not numeric; use srun with an explicit --cpus-per-task.\n'
            return 1
        fi
    else
        if command -v nproc >/dev/null 2>&1; then
            allocated_cpus=$(nproc); printf 'source=nproc\n'
        else
            allocated_cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || true)
            printf 'source=getconf _NPROCESSORS_ONLN\n'
        fi
        printf 'value=%s\n' "${allocated_cpus:-unavailable}"
        if [[ ! "${allocated_cpus}" =~ ^[0-9]+$ ]]; then
            printf 'Reason: the number of online logical CPUs could not be determined.\n'
            return 1
        fi
    fi
    if (( allocated_cpus < required_logical_cpus )); then
        printf 'Reason: %d logical CPUs are available; %s mode requires %d and will not oversubscribe.\n' \
            "${allocated_cpus}" "${benchmark_mode}" "${required_logical_cpus}"
        return 1
    fi
    printf 'status=PASS\n'
}
if ! check_hardware > "${hardware_log}" 2>&1; then
    printf 'Error: hardware check failed for %s mode. Log: %s\n' \
        "${benchmark_mode}" "${hardware_log}" >&2
    cat -- "${hardware_log}" >&2
    exit 1
fi

build_log="${results_directory}/build.log"
if ! {
    printf 'configured_at_utc=%s\nsource_directory=%s\nbuild_directory=%s\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${source_directory}" "${build_directory}"
    cmake -S "${source_directory}" -B "${build_directory}" -DCMAKE_BUILD_TYPE=Release
    cmake --build "${build_directory}" --clean-first --verbose
} > "${build_log}" 2>&1; then
    printf 'Error: Release build failed. Full log: %s\nLast 20 log lines:\n' "${build_log}" >&2
    tail -n 20 -- "${build_log}" >&2
    exit 1
fi

serial_executable="${build_directory}/wildfire"
openmp_executable="${build_directory}/wildfire_omp"
if [[ ! -x "${serial_executable}" || ! -x "${openmp_executable}" ]]; then
    printf 'Error: build did not produce both executables. Build log: %s\n' "${build_log}" >&2
    exit 1
fi
cp -- "${build_directory}/CMakeCache.txt" "${results_directory}/CMakeCache.txt"
git -C "${source_directory}" rev-parse HEAD > "${results_directory}/source-revision.txt"
git -C "${source_directory}" status --short >> "${results_directory}/source-revision.txt"
compiler=$(sed -n 's/^CMAKE_CXX_COMPILER:FILEPATH=//p' "${build_directory}/CMakeCache.txt" | head -n 1)
[[ -n "${compiler}" ]] || compiler=$(sed -n 's/^CMAKE_CXX_COMPILER:STRING=//p' "${build_directory}/CMakeCache.txt" | head -n 1)
{ printf 'CMAKE_CXX_COMPILER=%s\n' "${compiler}"; "${compiler}" --version; } \
    > "${results_directory}/compiler.txt" 2>&1
{
    hostname; uname -a
    if command -v lscpu >/dev/null 2>&1; then
        lscpu
        printf '\nLogical CPU to physical core mapping:\n'
        lscpu --extended=CPU,CORE,SOCKET,NODE,ONLINE || printf 'Mapping unavailable.\n'
    fi
} > "${results_directory}/node.txt" 2>&1
if command -v module >/dev/null 2>&1; then
    module list > "${results_directory}/modules.txt" 2>&1
else
    printf 'module unavailable\nLOADEDMODULES=%s\n' "${LOADEDMODULES:-unavailable}" \
        > "${results_directory}/modules.txt"
fi
env | LC_ALL=C sort | sed -n '/^SLURM_/p' > "${results_directory}/allocation.txt"
[[ -s "${results_directory}/allocation.txt" ]] || \
    printf 'No SLURM_ environment variables were set.\n' > "${results_directory}/allocation.txt"

raw_results="${results_directory}/raw-results.txt"
{
    printf 'source_revision=%s\n' "$(git -C "${source_directory}" rev-parse HEAD)"
    printf 'mode=%s grids=%s steps=%s repeats=%s thread_counts=%s cpu_time_diagnostic=%s\n' \
        "${benchmark_mode}" "${grid_sizes[*]}" "${steps}" "${repetitions}" \
        "${thread_counts[*]}" "${cpu_time_diagnostic}"
} > "${raw_results}"

run_openmp() {
    local thread_count=$1; shift
    OMP_NUM_THREADS="${thread_count}" OMP_DYNAMIC=false OMP_PROC_BIND=close OMP_PLACES=cores \
        "${openmp_executable}" "$@"
}
{
    printf 'OMP_DYNAMIC=false\nOMP_PROC_BIND=close\nOMP_PLACES=cores\nrequested_thread_counts=%s\n' \
        "${thread_counts[*]}"
    printf '%s\n' \
        'Team size and placement come from the first simulation update region and are printed after timing.' \
        'A valid OMP_PLACES=cores place is a physical core; its list identifies that core logical CPUs.'
} > "${results_directory}/threading.txt"

correctness_directory="${results_directory}/correctness"
mkdir -- "${correctness_directory}"
correctness_log="${correctness_directory}/checks.txt"
check_grid() {
    local case_name=$1; shift
    local serial_output="${correctness_directory}/${case_name}-serial.txt"
    local openmp_output="${correctness_directory}/${case_name}-openmp.txt"
    local difference="${correctness_directory}/${case_name}.diff"
    "${serial_executable}" "$@" --show-grid > "${serial_output}"
    run_openmp "${maximum_threads}" "$@" --show-grid > "${openmp_output}"
    if ! diff -u "${serial_output}" "${openmp_output}" > "${difference}"; then
        printf 'Error: grids differ for %s. Diff: %s\n' "${case_name}" "${difference}" >&2
        cat -- "${difference}" >&2; exit 1
    fi
    printf 'PASS case=%s arguments=%s --show-grid openmp_threads=%d\n' \
        "${case_name}" "$*" "${maximum_threads}" >> "${correctness_log}"
}
check_grid open-grid 5 2
check_grid firebreak 5 6 --firebreak
check_grid open-grid-129 129 100

thread_teams_csv="${results_directory}/thread-teams.csv"
thread_placement_csv="${results_directory}/thread-placement.csv"
printf '%s\n' 'requested_threads,actual_threads,openmp_num_places,unique_core_places,omp_dynamic,omp_proc_bind,omp_places' > "${thread_teams_csv}"
printf 'requested_threads,actual_threads,thread,core_place,logical_processors\n' > "${thread_placement_csv}"
for thread_count in "${thread_counts[@]}"; do
    placement_output="${results_directory}/thread-placement-threads${thread_count}.txt"
    {
        printf 'requested_threads=%s\n' "${thread_count}"
        printf 'command=OMP_NUM_THREADS=%q OMP_DYNAMIC=false OMP_PROC_BIND=close OMP_PLACES=cores %q 1 1 --thread-info\n' \
            "${thread_count}" "${openmp_executable}"
        run_openmp "${thread_count}" 1 1 --thread-info
    } > "${placement_output}" 2>&1
    actual_threads=$(awk -F= '$1=="openmp_team_size"{v=$2;n++} END{if(n!=1||v!~/^[0-9]+$/)exit 1;print v}' "${placement_output}")
    number_of_places=$(awk -F= '$1=="openmp_num_places"{v=$2;n++} END{if(n!=1||v!~/^[0-9]+$/)exit 1;print v}' "${placement_output}")
    dynamic_threads=$(awk -F= '$1=="openmp_dynamic"{v=$2;n++} END{if(n!=1||v!~/^[01]$/)exit 1;print v}' "${placement_output}")
    placement_rows=$(awk '/^openmp_thread=/{n++} END{print n+0}' "${placement_output}")
    unique_core_places=$(awk '/^openmp_thread=/{split($2,f,"=");if(f[2]~/^[0-9]+$/)p[f[2]]=1} END{for(i in p)n++;print n+0}' "${placement_output}")
    if (( actual_threads != thread_count || placement_rows != actual_threads || dynamic_threads != 0 )); then
        printf 'Error: invalid update-loop team record for %d requested threads. Log: %s\n' \
            "${thread_count}" "${placement_output}" >&2; exit 1
    fi
    if [[ -n "${SLURM_JOB_ID:-}" ]] && (( unique_core_places != actual_threads )); then
        printf 'Error: %d update threads used only %d physical core places. Log: %s\n' \
            "${actual_threads}" "${unique_core_places}" "${placement_output}" >&2; exit 1
    fi
    printf '%s,%s,%s,%s,%s,close,cores\n' "${thread_count}" "${actual_threads}" \
        "${number_of_places}" "${unique_core_places}" "${dynamic_threads}" >> "${thread_teams_csv}"
    awk -v requested="${thread_count}" -v actual="${actual_threads}" '
        /^openmp_thread=/{split($1,t,"=");split($2,p,"=");split($3,c,"=");
        printf "%s,%s,%s,%s,%s\n",requested,actual,t[2],p[2],c[2]}' \
        "${placement_output}" >> "${thread_placement_csv}"
done

actual_threads_for() {
    awk -F, -v requested="$1" 'NR>1&&$1==requested{v=$2;n++}END{if(n!=1)exit 1;print v}' "${thread_teams_csv}"
}

# Linux taskset can bind the serial process to all logical CPUs in the same
# physical-core place. Slurm runs require this; unsupported local hosts record it.
one_thread_place=$(awk -F, 'NR>1&&$1==1&&$3==0{print $4}' "${thread_placement_csv}")
one_thread_processors=$(awk -F, 'NR>1&&$1==1&&$3==0{print $5}' "${thread_placement_csv}")
serial_binding_method=unavailable
serial_binding_cpu_list=unavailable
serial_binding_status=unavailable
serial_binding_reason='OpenMP physical-core processor IDs were unavailable.'
serial_placement_log="${results_directory}/serial-placement.txt"
if [[ -n "${one_thread_processors}" && "${one_thread_processors}" != unavailable ]]; then
    if command -v taskset >/dev/null 2>&1; then
        serial_binding_method=taskset
        serial_binding_cpu_list=${one_thread_processors//;/,}
        if serial_verified_cpu_list=$(taskset --cpu-list "${serial_binding_cpu_list}" /bin/sh -c \
            "sed -n 's/^Cpus_allowed_list:[[:space:]]*//p' /proc/self/status" 2>> "${serial_placement_log}"); then
            if [[ "${serial_verified_cpu_list}" == "${serial_binding_cpu_list}" ]]; then
                serial_binding_status=verified
                serial_binding_reason='Child affinity exactly matches the one-thread OpenMP core processor set.'
            else
                serial_binding_status=failed
                serial_binding_reason="Requested ${serial_binding_cpu_list}; child reported ${serial_verified_cpu_list}."
            fi
        else
            serial_binding_status=failed
            serial_binding_reason='taskset could not launch and inspect the requested affinity.'
        fi
    else
        serial_binding_reason='taskset is unavailable on this host.'
    fi
fi
{
    printf 'openmp_one_thread_core_place=%s\n' "${one_thread_place:-unavailable}"
    printf 'openmp_one_thread_logical_processors=%s\n' "${one_thread_processors:-unavailable}"
    printf 'serial_binding_method=%s\nserial_binding_cpu_list=%s\nserial_binding_status=%s\nexplanation=%s\n' \
        "${serial_binding_method}" "${serial_binding_cpu_list}" "${serial_binding_status}" "${serial_binding_reason}"
} >> "${serial_placement_log}"
if [[ -n "${SLURM_JOB_ID:-}" && "${serial_binding_status}" != verified ]]; then
    printf 'Error: same-core serial binding is mandatory under Slurm. Log: %s\n' "${serial_placement_log}" >&2
    exit 1
fi
run_serial_benchmark() {
    if [[ "${serial_binding_status}" == verified ]]; then
        taskset --cpu-list "${serial_binding_cpu_list}" "${serial_executable}" "$@"
    else
        "${serial_executable}" "$@"
    fi
}

timings_csv="${results_directory}/timings.csv"
printf 'executable,size,steps,requested_threads,actual_threads,repeat,elapsed_seconds,process_cpu_seconds,average_logical_cpus\n' > "${timings_csv}"
run_case() {
    local name=$1 requested=$2 preflight=$3 size=$4 repeat=$5
    local file="${results_directory}/${name}-size${size}-threads${requested}-repeat${repeat}.txt"
    local cpu=not_requested ratio=not_requested
    {
        printf 'executable=%s size=%s steps=%s requested_threads=%s preflight_threads=%s repeat=%s\n' \
            "${name}" "${size}" "${steps}" "${requested}" "${preflight}" "${repeat}"
        if [[ "${name}" == wildfire_omp ]]; then
            printf 'command=OMP_NUM_THREADS=%q OMP_DYNAMIC=false OMP_PROC_BIND=close OMP_PLACES=cores %q %q %q --time --thread-info' \
                "${requested}" "${openmp_executable}" "${size}" "${steps}"
            if [[ "${cpu_time_diagnostic}" == true ]]; then
                printf ' --cpu-time\n'
                run_openmp "${requested}" "${size}" "${steps}" --time --thread-info --cpu-time
            else
                printf '\n'
                run_openmp "${requested}" "${size}" "${steps}" --time --thread-info
            fi
        else
            if [[ "${serial_binding_status}" == verified ]]; then
                printf 'command=taskset --cpu-list %q %q %q %q --time' "${serial_binding_cpu_list}" "${serial_executable}" "${size}" "${steps}"
            else
                printf 'command=%q %q %q --time' "${serial_executable}" "${size}" "${steps}"
            fi
            if [[ "${cpu_time_diagnostic}" == true ]]; then
                printf ' --cpu-time\n'
                run_serial_benchmark "${size}" "${steps}" --time --cpu-time
            else
                printf '\n'
                run_serial_benchmark "${size}" "${steps}" --time
            fi
        fi
    } > "${file}" 2>&1
    elapsed=$(sed -n 's/^elapsed_seconds=//p' "${file}")
    if [[ ! "${elapsed}" =~ ^[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$ ]]; then
        printf 'Error: invalid elapsed time. Run log: %s\n' "${file}" >&2; exit 1
    fi
    if [[ "${cpu_time_diagnostic}" == true ]]; then
        cpu=$(sed -n 's/^process_cpu_seconds=//p' "${file}")
        ratio=$(sed -n 's/^average_logical_cpus=//p' "${file}")
        numeric='^[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$'
        if [[ ! "${cpu}" =~ ${numeric} && "${cpu}" != unavailable ]] || \
           [[ ! "${ratio}" =~ ${numeric} && "${ratio}" != unavailable ]]; then
            printf 'Error: invalid CPU-time diagnostic. Run log: %s\n' "${file}" >&2; exit 1
        fi
    fi
    if [[ "${name}" == wildfire_omp ]]; then
        actual=$(awk -F= '$1=="openmp_team_size"{v=$2;n++}END{if(n!=1)exit 1;print v}' "${file}")
        if (( actual != preflight )); then
            printf 'Error: preflight team %d, timed update team %d. Run log: %s\n' "${preflight}" "${actual}" "${file}" >&2; exit 1
        fi
        if (( requested == 1 )) && [[ "${serial_binding_status}" == verified ]]; then
            timed_processors=$(awk '/^openmp_thread=0 /{split($3,p,"=");print p[2]}' "${file}")
            if [[ "${timed_processors}" != "${one_thread_processors}" ]]; then
                printf 'Error: timed one-thread OpenMP run moved from the serial-bound core. Log: %s\n' "${file}" >&2; exit 1
            fi
        fi
    else
        actual=1
    fi
    printf 'observed_actual_threads=%s\n' "${actual}" >> "${file}"
    cat -- "${file}" >> "${raw_results}"
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "${name}" "${size}" "${steps}" \
        "${requested}" "${actual}" "${repeat}" "${elapsed}" "${cpu}" "${ratio}" >> "${timings_csv}"
}
for size in "${grid_sizes[@]}"; do
    for (( repeat=1; repeat<=repetitions; repeat++ )); do
        run_case wildfire 1 1 "${size}" "${repeat}"
        for requested in "${thread_counts[@]}"; do
            actual=$(actual_threads_for "${requested}")
            run_case wildfire_omp "${requested}" "${actual}" "${size}" "${repeat}"
        done
    done
done

statistics_for() {
    awk -F, -v exe="$1" -v size="$2" -v threads="$3" -v expected="${repetitions}" '
        NR>1&&$1==exe&&$2==size&&$4==threads{n++;x=$7+0;d=x-m;m+=d/n;s+=d*(x-m)}
        END{if(n!=expected||n<2)exit 1;printf "%.9g,%.9g",m,sqrt(s/(n-1))}' "${timings_csv}"
}
averages_csv="${results_directory}/averages.csv"
printf '%s\n' 'executable,size,steps,requested_threads,actual_threads,repetitions,average_seconds,sample_stddev_seconds,speedup_vs_serial' > "${averages_csv}"
for size in "${grid_sizes[@]}"; do
    stats=$(statistics_for wildfire "${size}" 1); serial_mean=${stats%%,*}; serial_sd=${stats#*,}
    printf 'wildfire,%s,%s,1,1,%s,%s,%s,1\n' "${size}" "${steps}" "${repetitions}" "${serial_mean}" "${serial_sd}" >> "${averages_csv}"
    for requested in "${thread_counts[@]}"; do
        actual=$(actual_threads_for "${requested}")
        stats=$(statistics_for wildfire_omp "${size}" "${requested}"); mean=${stats%%,*}; sd=${stats#*,}
        speedup=$(awk -v serial="${serial_mean}" -v parallel="${mean}" 'BEGIN{printf "%.9g",serial/parallel}')
        printf 'wildfire_omp,%s,%s,%s,%s,%s,%s,%s,%s\n' "${size}" "${steps}" "${requested}" \
            "${actual}" "${repetitions}" "${mean}" "${sd}" "${speedup}" >> "${averages_csv}"
    done
done
printf 'completed_at_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${results_directory}/completed.txt"
printf 'Benchmark complete: %s\n' "${results_directory}"
