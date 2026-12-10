#!/usr/bin/env bash
set -euo pipefail

original_invocation=("$0" "$@")
usage() {
  printf '%s\n' \
    'Usage: benchmark_mpi_cuda.sh [--quick] [--ranks 1,2,4,8] [BUILD_DIRECTORY]' \
    '  --quick   Small local smoke benchmark (2 repetitions).'
}

quick=false
ranks_requested="1,2,4"
positionals=()
while (( $#)); do
  case "$1" in
    --quick) quick=true ;;
    --ranks) shift; ranks_requested=${1:-} ;;
    --help|-h) usage; exit 0 ;;
    *) positionals+=("$1") ;;
  esac
  shift
done
if (( ${#positionals[@]} > 1)); then usage >&2; exit 2; fi

script_directory=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_directory=$(cd -- "${script_directory}/.." && pwd)
build_directory=${positionals[0]:-"${source_directory}/build-mpi-cuda"}
mpi_cuda_executable="${build_directory}/wildfire_mpi_cuda"
serial_executable="${build_directory}/wildfire"
single_gpu_executable="${build_directory}/wildfire_cuda"

[[ -n "${ranks_requested}" && "${ranks_requested}" != ,* && "${ranks_requested}" != *, && "${ranks_requested}" != *,,* ]] || { printf 'Error: malformed --ranks list: %s\n' "${ranks_requested}" >&2; exit 2; }
IFS=',' read -r -a rank_counts <<< "${ranks_requested}"
seen_ranks=' '
for rank_count in "${rank_counts[@]}"; do
  case "${rank_count}" in 1|2|4|8) ;; *) printf 'Error: unsupported rank count %s; expected 1, 2, 4, or 8.\n' "${rank_count}" >&2; exit 2 ;; esac
  if [[ "${seen_ranks}" == *" ${rank_count} "* ]]; then
    printf 'Error: duplicate rank count %s.\n' "${rank_count}" >&2; exit 2
  fi
  seen_ranks="${seen_ranks}${rank_count} "
done

if [[ ! -x "${mpi_cuda_executable}" ]]; then
  printf 'Error: missing MPI+CUDA executable: %s\n' "${mpi_cuda_executable}" >&2; exit 1
fi
if [[ ! -x "${serial_executable}" || ! -x "${single_gpu_executable}" ]]; then
  printf 'Error: benchmark requires serial and existing single-GPU executables.\n' >&2; exit 1
fi

repetitions=5
steps=500
mode=full
if [[ "${quick}" == true ]]; then mode=quick; repetitions=2; steps=10; fi

node_name=$(hostname -s); job_id=${SLURM_JOB_ID:-nojob}; timestamp=$(date -u +%Y%m%dT%H%M%SZ)
results_root="${source_directory}/results"
results_directory="${results_root}/${timestamp}-${node_name}-job${job_id}-pid$$-${mode}-mpi-cuda"
mkdir -p -- "${results_root}"
mkdir -- "${results_directory}" || { printf 'Error: result directory collision: %s\n' "${results_directory}" >&2; exit 1; }
printf 'results_directory=%s\n' "${results_directory}"

completion_status=failed
record_completion() {
  printf 'completion_status=%s\ncompleted_at_utc=%s\n' "${completion_status}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${results_directory}/completion.txt"
}
trap 'record_completion' EXIT

{
  printf 'started_at_utc=%s\nsource_directory=%s\nbuild_directory=%s\nmode=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${source_directory}" "${build_directory}" "${mode}"
  printf 'invocation='; printf '%q ' "${original_invocation[@]}"; printf '\n'
  printf 'ranks_requested=%s\nsteps=%s\nrepetitions=%s\n' "${ranks_requested}" "${steps}" "${repetitions}"
} > "${results_directory}/metadata.txt"
git -C "${source_directory}" rev-parse HEAD > "${results_directory}/source-revision.txt"
git -C "${source_directory}" status --short >> "${results_directory}/source-revision.txt"
cp -- "${build_directory}/CMakeCache.txt" "${results_directory}/CMakeCache.txt" 2>/dev/null || true
env | LC_ALL=C sort | sed -n '/^SLURM_/p' > "${results_directory}/allocation.txt"
[[ -s "${results_directory}/allocation.txt" ]] || printf 'No SLURM_ environment variables were set.\n' > "${results_directory}/allocation.txt"

if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=index,name,memory.total,uuid --format=csv,noheader > "${results_directory}/gpu.txt" 2>&1 || true
else
  printf 'nvidia-smi unavailable\n' > "${results_directory}/gpu.txt"
fi

run_mpi() {
  local ranks=$1; shift
  if [[ -n "${SLURM_JOB_ID:-}" ]] && command -v srun >/dev/null 2>&1; then
    local nodes=1
    if (( ranks > 4 )); then nodes=2; fi
    local ntasks_per_node="${ranks}"
    if (( nodes == 2)); then ntasks_per_node=4; fi
    srun --nodes="${nodes}" --ntasks="${ranks}" --ntasks-per-node="${ntasks_per_node}" --gpus-per-task=1 --cpu-bind=cores "$@"
  elif command -v mpirun >/dev/null 2>&1; then
    mpirun -np "${ranks}" "$@"
  else
    printf 'Error: no supported MPI launcher.\n' >&2; return 1
  fi
}

correctness_directory="${results_directory}/correctness"
mkdir -- "${correctness_directory}"
if ! "${source_directory}/scripts/validate_mpi_cuda.sh" \
    --ranks "${ranks_requested}" "${build_directory}" \
    > "${correctness_directory}/validate.txt" 2>&1; then
  printf 'Error: MPI+CUDA correctness validation failed. Log: %s\n' "${correctness_directory}/validate.txt" >&2
  exit 1
fi

raw_results="${results_directory}/raw-results.txt"
timings_csv="${results_directory}/timings.csv"
averages_csv="${results_directory}/averages.csv"
printf 'scaling,size,rows,columns,ranks,repetition,distributed_update_loop_seconds,raw_output\n' > "${timings_csv}"
diagnostics_csv="${results_directory}/diagnostics.csv"
printf 'scaling,size,rows,columns,ranks,compute_max_seconds,halo_staging_max_seconds,mpi_exchange_max_seconds,halo_upload_max_seconds,local_grid_initialization_max_seconds,final_result_transfer_max_seconds,raw_output\n' > "${diagnostics_csv}"
single_gpu_csv="${results_directory}/single-gpu-timings.csv"
printf 'size,repetition,elapsed_seconds,upload_seconds,download_seconds,host_input_to_host_result_seconds,raw_output\n' > "${single_gpu_csv}"
printf 'run=0\n' > "${raw_results}"

if [[ "${quick}" == true ]]; then
  strong_sizes=(129 256)
  weak_local_rows=(129 256)
else
  strong_sizes=(8192 16384 32768)
  weak_local_rows=(4096)
fi

run_configuration() {
  local scaling=$1 size=$2 ranks=$3 columns=$4
  for repetition in $(seq 1 "${repetitions}"); do
    local raw="${results_directory}/raw-${scaling}-${size}-r${ranks}-rep${repetition}.txt"
    local command=("${mpi_cuda_executable}" "$size" "$columns" "$steps" --time)
    if ! {
      printf 'command='; printf '%q ' "${command[@]}"; printf '\n'
      run_mpi "$ranks" "${command[@]}"
    } > "${raw}" 2>&1; then
      printf 'Error: MPI+CUDA run failed for scaling=%s size=%s ranks=%s repetition=%s. Raw: %s\n' \
        "$scaling" "$size" "$ranks" "$repetition" "$raw" >&2
      exit 1
    fi
    if [[ ! -s "${raw}" ]]; then printf 'Error: empty raw output: %s\n' "${raw}" >&2; exit 1; fi
    {
      printf 'scaling=%s size=%s ranks=%s repetition=%s\n' "${scaling}" "$size" "$ranks" "$repetition"
      cat -- "${raw}"; printf '\n'
    } >> "${raw_results}"

    local distributed=$(sed -n 's/^distributed_update_loop_seconds=//p' "${raw}" | tail -n1)
    for pair in distributed:"${distributed}"; do
      local name=${pair%%:*}; local value=${pair#*:}
      if [[ ! "${value}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$ ]]; then
        printf 'Error: missing/malformed %s in %s\n' "${name}" "${raw}" >&2; exit 1
      fi
    done
    printf '%s,%s,%s,%s,%s,%s,%s,%s\n' \
      "$scaling" "$size" "$size" "$columns" "$ranks" "$repetition" \
      "$distributed" "$(basename "$raw")" >> "${timings_csv}"
  done

  local diagnostic_raw="${results_directory}/diagnostic-${scaling}-${size}-r${ranks}.txt"
  local diagnostic_command=("${mpi_cuda_executable}" "$size" "$columns" "$steps" --time --diagnostic)
  if ! {
    printf 'command='; printf '%q ' "${diagnostic_command[@]}"; printf '\n'
    run_mpi "$ranks" "${diagnostic_command[@]}"
  } > "${diagnostic_raw}" 2>&1; then
    printf 'Error: MPI+CUDA diagnostic run failed for scaling=%s size=%s ranks=%s. Raw: %s\n' \
      "$scaling" "$size" "$ranks" "$diagnostic_raw" >&2
    exit 1
  fi
  local compute=$(sed -n 's/^max_compute_seconds=//p' "${diagnostic_raw}" | tail -n1)
  local staging=$(sed -n 's/^max_halo_staging_seconds=//p' "${diagnostic_raw}" | tail -n1)
  local exchange=$(sed -n 's/^max_mpi_exchange_seconds=//p' "${diagnostic_raw}" | tail -n1)
  local halo_upload=$(sed -n 's/^max_halo_upload_seconds=//p' "${diagnostic_raw}" | tail -n1)
  local initialization=$(sed -n 's/^local_grid_initialization_max_seconds=//p' "${diagnostic_raw}" | tail -n1)
  local transfer=$(sed -n 's/^final_result_transfer_max_seconds=//p' "${diagnostic_raw}" | tail -n1)
  for pair in compute:"${compute}" staging:"${staging}" exchange:"${exchange}" \
      halo_upload:"${halo_upload}" initialization:"${initialization}" transfer:"${transfer}"; do
    local name=${pair%%:*}; local value=${pair#*:}
    if [[ ! "${value}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$ ]]; then
      printf 'Error: missing/malformed diagnostic %s in %s\n' \
        "${name}" "${diagnostic_raw}" >&2; exit 1
    fi
  done
  printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
    "$scaling" "$size" "$size" "$columns" "$ranks" "$compute" "$staging" \
    "$exchange" "$halo_upload" "$initialization" "$transfer" \
    "$(basename "$diagnostic_raw")" >> "${diagnostics_csv}"
}

for size in "${strong_sizes[@]}"; do
  for repetition in $(seq 1 "${repetitions}"); do
    raw="${results_directory}/raw-single-gpu-${size}-rep${repetition}.txt"
    if ! run_mpi 1 "${single_gpu_executable}" "$size" "$steps" \
        --block-size 256 --time > "${raw}" 2>&1; then
      printf 'Error: existing single-GPU baseline failed. Raw: %s\n' "${raw}" >&2; exit 1
    fi
    elapsed=$(sed -n 's/^elapsed_seconds=//p' "${raw}" | tail -n1)
    upload=$(sed -n 's/^upload_seconds=//p' "${raw}" | tail -n1)
    download=$(sed -n 's/^download_seconds=//p' "${raw}" | tail -n1)
    host=$(sed -n 's/^host_input_to_host_result_seconds=//p' "${raw}" | tail -n1)
    for value in "${elapsed}" "${upload}" "${download}" "${host}"; do
      [[ "${value}" =~ ^([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+)?$ ]] || { printf 'Error: malformed single-GPU timing in %s\n' "${raw}" >&2; exit 1; }
    done
    printf '%s,%s,%s,%s,%s,%s,%s\n' "$size" "$repetition" "$elapsed" "$upload" "$download" "$host" "$(basename "$raw")" >> "${single_gpu_csv}"
  done
done

for size in "${strong_sizes[@]}"; do
  for rank_count in "${rank_counts[@]}"; do
    run_configuration strong "$size" "$rank_count" "$size"
  done
done

for rank_count in "${rank_counts[@]}"; do
  for local_rows in "${weak_local_rows[@]}"; do
    if [[ "${quick}" == true ]]; then rows=$((local_rows*rank_count)); cols=128; else rows=$((4096*rank_count)); cols=16384; fi
    run_configuration weak "$rows" "$rank_count" "$cols"
  done
done

python3 - "${timings_csv}" "${averages_csv}" "${repetitions}" "${quick}" "${ranks_requested}" <<'PY'
import csv, statistics, sys
source, target, expected = sys.argv[1], sys.argv[2], int(sys.argv[3])
quick, ranks_text = sys.argv[4] == 'true', sys.argv[5]
rank_counts = [int(value) for value in ranks_text.split(',')]
strong_sizes = [129,256] if quick else [8192,16384,32768]
expected_keys = set()
for size in strong_sizes:
    for ranks in rank_counts:
        expected_keys.add(('strong', str(size), str(ranks)))
for ranks in rank_counts:
    if quick:
        for local_rows in (129,256):
            expected_keys.add(('weak', str(local_rows*ranks), str(ranks)))
    else:
        expected_keys.add(('weak', str(4096*ranks), str(ranks)))
with open(source, newline='') as f:
    rows = list(csv.DictReader(f))
configs = {}
for row in rows:
    key = (row['scaling'], row['size'], row['ranks'])
    configs.setdefault(key, []).append(row)
missing_keys = expected_keys - set(configs)
if missing_keys:
    raise SystemExit(f'missing expected benchmark configurations: {sorted(missing_keys)}')
fields = ['distributed_update_loop_seconds']
with open(target, 'w', newline='') as f:
    writer = csv.writer(f)
    writer.writerow(['scaling','size','ranks','repetitions'] + [name+'_mean' for name in fields] + [name+'_sample_sd' for name in fields])
    for key in sorted(configs):
        group = configs[key]
        if len(group) != expected:
            raise SystemExit(f'incomplete repetitions for {key}: {len(group)} != {expected}')
        output = list(key) + [str(expected)]
        for field in fields:
            values = [float(row[field]) for row in group]
            output.append(format(statistics.mean(values), '.17g'))
        for field in fields:
            values = [float(row[field]) for row in group]
            output.append(format(statistics.stdev(values) if len(values)>1 else 0.0, '.17g'))
        writer.writerow(output)
PY

completion_status=completed
record_completion
trap - EXIT
printf 'timed_runs=' >> "${results_directory}/completion.txt"
awk 'END{print NR-1}' "${timings_csv}" >> "${results_directory}/completion.txt"
