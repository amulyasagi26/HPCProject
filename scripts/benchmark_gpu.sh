#!/usr/bin/env bash
set -euo pipefail

original_invocation=("$0" "$@")

usage() {
    printf '%s\n' \
        'Usage: benchmark_gpu.sh [--quick] [BUILD_DIRECTORY]' \
        '  --quick  Grid sizes 129 and 512, all block sizes, two repeats.'
}

quick_mode=false
positionals=()
while (( $# )); do
    case "$1" in
        --quick) quick_mode=true ;;
        --help|-h) usage; exit 0 ;;
        --) shift; while (( $# )); do positionals+=("$1"); shift; done; break ;;
        -*) printf 'Error: unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
        *) positionals+=("$1") ;;
    esac
    shift
done
if (( ${#positionals[@]} > 1 )); then printf 'Error: expected at most BUILD_DIRECTORY.\n' >&2; usage >&2; exit 2; fi

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_directory=$(cd -- "${script_directory}/.." && pwd)
build_directory=${positionals[0]:-"${source_directory}/build-cuda"}
results_root="${source_directory}/results"
mode=full
grid_sizes=(512 1024 2048 4096 8192 16384)
block_sizes=(128 256 512)
steps=100
repetitions=5
if [[ "${quick_mode}" == true ]]; then
    mode=quick
    grid_sizes=(129 512)
    repetitions=2
fi

node_name=$(hostname -s)
job_id=${SLURM_JOB_ID:-nojob}
timestamp=$(date -u +%Y%m%dT%H%M%SZ)
results_directory="${results_root}/${timestamp}-${node_name}-job${job_id}-pid$$-${mode}-gpu"
mkdir -p -- "${results_root}"
if ! mkdir -- "${results_directory}"; then
    printf 'Error: results directory already exists: %s\n' "${results_directory}" >&2; exit 1
fi
printf 'results_directory=%s\n' "${results_directory}"

completion_status=failed
record_completion() {
    printf 'completion_status=%s\ncompleted_at_utc=%s\n' \
        "${completion_status}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        > "${results_directory}/completion.txt"
}
trap 'record_completion' EXIT

cuda_executable="${build_directory}/wildfire_cuda"
serial_executable="${build_directory}/wildfire"
if [[ ! -x "${serial_executable}" || ! -x "${cuda_executable}" ]]; then
    printf 'Error: expected serial and CUDA executables: %s and %s\n' \
        "${serial_executable}" "${cuda_executable}" >&2
    exit 1
fi

{
    printf 'started_at_utc=%s\nsource_directory=%s\nbuild_directory=%s\nmode=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${source_directory}" "${build_directory}" "${mode}"
    printf 'grids=%s\nblock_sizes=%s\nsteps=%s\nrepetitions=%s\n' "${grid_sizes[*]}" "${block_sizes[*]}" "${steps}" "${repetitions}"
    printf 'invocation='; printf '%q ' "${original_invocation[@]}"; printf '\n'
} > "${results_directory}/metadata.txt"

git -C "${source_directory}" rev-parse HEAD > "${results_directory}/source-revision.txt"
git -C "${source_directory}" status --short >> "${results_directory}/source-revision.txt"
cp -- "${build_directory}/CMakeCache.txt" "${results_directory}/CMakeCache.txt" 2>/dev/null || true
{
    if [[ -n "${CMAKE_CXX_COMPILER:-}" ]]; then "${CMAKE_CXX_COMPILER}" --version; fi
    if command -v nvcc >/dev/null 2>&1; then nvcc --version; fi
} > "${results_directory}/compiler-build.txt" 2>&1
if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi --query-gpu=index,name,memory.total,compute_cap --format=csv,noheader > "${results_directory}/gpu.txt" 2>&1 || printf 'nvidia-smi unavailable\n' > "${results_directory}/gpu.txt"
else
    printf 'nvidia-smi unavailable\n' > "${results_directory}/gpu.txt"
fi
env | LC_ALL=C sort | sed -n '/^SLURM_/p' > "${results_directory}/allocation.txt"
[[ -s "${results_directory}/allocation.txt" ]] || printf 'No SLURM_ environment variables were set.\n' > "${results_directory}/allocation.txt"

correctness_directory="${results_directory}/correctness"
mkdir -- "${correctness_directory}"
if ! "${source_directory}/scripts/validate_cuda.sh" "${build_directory}" \
        > "${correctness_directory}/validate.txt" 2>&1; then
    printf 'Error: CUDA correctness validation failed. Log: %s\n' \
        "${correctness_directory}/validate.txt" >&2
    exit 1
fi

raw_results="${results_directory}/raw-results.txt"
timings_csv="${results_directory}/timings.csv"
averages_csv="${results_directory}/averages.csv"
printf 'size,block_size,repetition,upload_seconds,update_loop_seconds,download_seconds,host_input_to_host_result_seconds,elapsed_seconds,gpu_model,cuda_block_dimensions,cuda_grid_dimensions,raw_output\n' > "${timings_csv}"
{
    printf 'source_revision=%s\nmode=%s grid_sizes=%s block_sizes=%s steps=%s repetitions=%s\n' "$(git -C "${source_directory}" rev-parse HEAD)" "${mode}" "${grid_sizes[*]}" "${block_sizes[*]}" "${steps}" "${repetitions}"
} > "${raw_results}"

awk_mean_sd() {
    awk -F, -v size="$1" -v block="$2" -v column="$3" '
      $1==size && $2==block {x[++n]=$column}
      END {if(n<1){print "NA,NA";exit} m=0;for(i=1;i<=n;i++)m+=x[i];m/=n;
           if(n<2){printf "%.17g,0\n",m;exit} s=0;for(i=1;i<=n;i++)s+=(x[i]-m)*(x[i]-m);
           printf "%.17g,%.17g\n",m,sqrt(s/(n-1))}' "${timings_csv}"
}

run_number=0
for size in "${grid_sizes[@]}"; do
  for block_size in "${block_sizes[@]}"; do
    for repetition in $(seq 1 "${repetitions}"); do
      run_number=$((run_number + 1))
      raw="${results_directory}/raw-size${size}-block${block_size}-rep${repetition}.txt"
      command=("${cuda_executable}" "$size" "$steps" --block-size "$block_size" --time)
      {
        printf 'command='; printf '%q ' "${command[@]}"; printf '\n'
        "${command[@]}"
      } > "${raw}" 2>&1
      if ! grep -q '^size=' "${raw}"; then
          printf 'Error: timed run failed for size=%s block=%s repeat=%s. Raw: %s\n' "$size" "$block_size" "$repetition" "$raw" >&2
          exit 1
      fi
      {
        printf 'run=%d command=' "$run_number"; printf '%q ' "${command[@]}"; printf '\n'
        cat -- "${raw}"
        printf '\n'
      } >> "${raw_results}"

      gpu_model=$(sed -n 's/^gpu_model=//p' "${raw}" | tr ',' ' ' | tr '\n' ' ')
      cuda_block=$(sed -n 's/^cuda_block_dimensions=//p' "${raw}" | tr -d '\n')
      cuda_grid=$(sed -n 's/^cuda_grid_dimensions=//p' "${raw}" | tr -d '\n')
      upload=$(sed -n 's/^upload_seconds=//p' "${raw}")
      update=$(sed -n 's/^update_loop_seconds=//p' "${raw}")
      download=$(sed -n 's/^download_seconds=//p' "${raw}")
      host=$(sed -n 's/^host_input_to_host_result_seconds=//p' "${raw}")
      elapsed=$(sed -n 's/^elapsed_seconds=//p' "${raw}")

      if [[ "${cuda_block}" != "${block_size}x1x1" ]]; then
          printf 'Error: run reported block dimensions %s; expected %sx1x1. Raw: %s\n' \
              "${cuda_block:-missing}" "${block_size}" "${raw}" >&2
          exit 1
      fi
      for timing_name in upload update download host elapsed; do
          case "${timing_name}" in
              upload) timing_value=${upload} ;;
              update) timing_value=${update} ;;
              download) timing_value=${download} ;;
              host) timing_value=${host} ;;
              elapsed) timing_value=${elapsed} ;;
          esac
          if [[ ! "${timing_value}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$ ]]; then
              printf 'Error: missing or malformed %s_seconds in %s\n' \
                  "${timing_name}" "${raw}" >&2
              exit 1
          fi
      done
      printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
          "$size" "$block_size" "$repetition" "$upload" "$update" "$download" "$host" "$elapsed" \
          "${gpu_model:-unknown}" "$cuda_block" "$cuda_grid" "$(basename "$raw")" >> "${timings_csv}"
    done
  done
done

for size in "${grid_sizes[@]}"; do
  for block_size in "${block_sizes[@]}"; do
    actual_repetitions=$(awk -F, -v size="$size" -v block="$block_size" \
        '$1==size && $2==block {n++} END{print n+0}' "${timings_csv}")
    if (( actual_repetitions != repetitions )); then
        printf 'Error: configuration size=%s block=%s has %d repetitions; expected %d. Raw logs: %s\n' \
            "$size" "$block_size" "$actual_repetitions" "$repetitions" "${results_directory}" >&2
        exit 1
    fi
  done
done

printf 'size,block_size,upload_mean,upload_sample_sd,update_mean,update_sample_sd,download_mean,download_sample_sd,host_mean,host_sample_sd,elapsed_mean,elapsed_sample_sd,repetitions\n' > "${averages_csv}"
for size in "${grid_sizes[@]}"; do
  for block_size in "${block_sizes[@]}"; do
    um=$(awk_mean_sd "$size" "$block_size" 4); update_stats=$(awk_mean_sd "$size" "$block_size" 5)
    dm=$(awk_mean_sd "$size" "$block_size" 6); hm=$(awk_mean_sd "$size" "$block_size" 7)
    em=$(awk_mean_sd "$size" "$block_size" 8)
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$size" "$block_size" "${um%,*}" "${um#*,}" "${update_stats%,*}" "${update_stats#*,}" "${dm%,*}" "${dm#*,}" "${hm%,*}" "${hm#*,}" "${em%,*}" "${em#*,}" "$repetitions" >> "${averages_csv}"
  done
done

completion_status=completed
record_completion
trap - EXIT
printf 'timed_runs=%s\n' "$run_number" >> "${results_directory}/completion.txt"
printf 'completion_status=completed timed_runs=%d\n' "$run_number"
