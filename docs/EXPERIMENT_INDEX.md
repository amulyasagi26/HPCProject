# Wildfire experiment index

This directory contains the compact, reviewable experiment record. Raw result
directories and archives, CMake build trees, and Nsight profiler databases are
retained outside Git. The Markdown analyses, compact CSV, and exported PNG
figures below are derived artifacts; each entry records the source revision and
the timing boundary needed to interpret it.

## Evidence conventions

- **Measured** means the statement is supported by the linked saved output.
- **Possible explanation** means a mechanism is plausible but was not isolated
  by these measurements. The analyses label such explanations explicitly.
- Kernel-active intervals in an application trace are not SM utilization.
  These experiments do not establish SM utilization, power, energy, or achieved
  memory bandwidth, and no result in this directory should be cited as doing so.

## Indexed experiments

| Result | Source commit | Hardware and placement | Configuration and repetitions | Timing boundary |
| --- | --- | --- | --- | --- |
| [CPU baseline](analysis/cpu/Wildfire_CPU_Baseline_Analysis_20261209.md) and [scaling figure](figures/Wildfire_CPU_Scaling_20261209.png) | [`c0255a5`](https://github.com/amulyasagi26/HPCProject/commit/c0255a56566353610deb0854e626e862f6b9dcbd) | Perlmutter CPU node nid200074; AMD EPYC 7763; one socket; recorded serial and OpenMP core placement | 512², 1024², 2048², 4096²; 100 steps; serial and 1/2/4/8/16/32/64 OpenMP threads; 5 repetitions per configuration, 160 timed samples | Update-and-swap loop only; initialization, final counts, and output excluded |
| [CPU occupancy diagnostic](analysis/cpu/Wildfire_CPU_Diagnostic_Analysis_20261209.md) | [`c0255a5`](https://github.com/amulyasagi26/HPCProject/commit/c0255a56566353610deb0854e626e862f6b9dcbd) | Same allocation, node, compiler, binding, and placement controls as the CPU baseline | Same 32 configurations; 5 repetitions each, 160 timed samples; a separate follow-up sweep using `--cpu-time` | Wall and process CPU clocks bracket the same update-and-swap loop; CPU/wall is average process CPU occupancy, not a sampled activity trace |
| [CPU sample profiles](analysis/cpu/Wildfire_CPU_Profile_Analysis_20261209.md) and [sample figure](figures/Wildfire_CPU_Profile_Samples_20261209.png) | Paired CPU baseline: [`c0255a5`](https://github.com/amulyasagi26/HPCProject/commit/c0255a56566353610deb0854e626e862f6b9dcbd); the compact profile record does not repeat the revision | Perlmutter CPU node nid200074; allocations 62928550 and 62929401; recorded 16- and 64-thread OpenMP binding | One profiled process for 512²/16 threads, 512²/64 threads, and 4096²/64 threads; 100 steps each | Whole-process CPU samples and scheduler records; no trace marker isolates the update window; profiled application timer remains a separate, perturbed update-loop observation |
| [Single-GPU CUDA analysis](analysis/gpu/Wildfire_GPU_Analysis_20261209.md), [compact CSV](data/Wildfire_GPU_Summary_20261209.csv), [CPU/GPU figure](figures/Wildfire_CPU_GPU_Comparison_20261209.png), and [timeline figure](figures/Wildfire_GPU_Timelines_20261209.png) | [`89444ac`](https://github.com/amulyasagi26/HPCProject/commit/89444ac) | Perlmutter GPU node nid200288; one NVIDIA A100-SXM4-80GB (81,920 MiB), UUID recorded in the analysis | 512², 1024², 2048², 4096²; 100 steps; 256×1×1 block; 5 process repetitions per size, 20 timed runs; 2 separate profiled executions | Separate synchronized upload, completed update loop, and download intervals; enclosing prepared-host-input-to-host-result interval excludes allocation, host initialization, result counting, and printing |
| [Complete-process serial/CUDA follow-up](analysis/gpu/Wildfire_Startup_Analysis_20261209.md) | [`89444ac`](https://github.com/amulyasagi26/HPCProject/commit/89444ac) | Same Perlmutter 80 GB A100 experiment allocation as the single-GPU analysis | Serial and CUDA at 512² and 4096²; 100 steps; 5 fresh-process repetitions for each of 4 groups, 20 measurements | External process wall time, from process invocation through exit; internal update-loop timing retained separately |
| [Single-GPU block/workload sweep](analysis/gpu/Wildfire_GPU_Sweep_Analysis_20261209.md) | [`1ee5cce`](https://github.com/amulyasagi26/HPCProject/commit/1ee5cce7e01611616916b0776855260ed42d34a8) | One Perlmutter NVIDIA A100-SXM4-80GB | 512² through 16384²; blocks 128/256/512; 100 steps; 18 configurations × 5 repetitions = 90 timings; 14 small-grid full-grid correctness checks | Synchronized update loop plus separately reported upload/download and prepared-host-input-to-host-result fields; allocation and fresh-process startup excluded |
| [Six single-GPU profiles](analysis/gpu/Wildfire_GPU_Final_Profile_Analysis_20261209.md), [profile CSV](data/Wildfire_GPU_Final_Profile_Summary_20261209.csv), and [timeline figure](figures/Wildfire_GPU_Final_Timelines_20261209.png) | [`1ee5cce`](https://github.com/amulyasagi26/HPCProject/commit/1ee5cce7e01611616916b0776855260ed42d34a8) | One Perlmutter NVIDIA A100-SXM4-80GB | Six separate 100-step processes spanning 512², 2048², and 16384² with selected blocks; one trace per configuration | Profiled upload-through-download, application update wall time, and first-to-last-kernel window are distinct; traces may perturb timing and do not include fresh-process startup in the application interval |
| [MPI+CUDA 1/2/4-GPU baseline](analysis/mpi_cuda/Wildfire_MPI_CUDA_1_2_4_GPU_Analysis_20261209.md) | [`921646c`](https://github.com/amulyasagi26/HPCProject/commit/921646cb63815817399a11468899b9d41be2ecfe) | One Perlmutter node, four NVIDIA A100-SXM4-40GB GPUs; job 62945966 | 12 scaling configurations × 5 repetitions = 60 timings; 27 complete small-grid checks; 12 separate diagnostics; 15 standalone comparisons | Maximum-rank synchronized update-loop wall time; initialization and final retrieval excluded; diagnostics add synchronizations and their per-phase maxima are not additive |
| [MPI+CUDA 1/2/4/8-GPU study](analysis/mpi_cuda/Wildfire_MPI_CUDA_8GPU_Analysis_20261209.md), [scaling CSV](data/Wildfire_MPI_CUDA_8GPU_Summary_20261209.csv), and [scaling figure](figures/Wildfire_MPI_CUDA_8GPU_Scaling_20261209.png) | [`921646c`](https://github.com/amulyasagi26/HPCProject/commit/921646cb63815817399a11468899b9d41be2ecfe) | Two Perlmutter nodes, eight NVIDIA A100-SXM4-40GB GPUs, four per node; same-allocation 1/2/4 controls; job 62946710 | 16 scaling configurations × 5 repetitions = 80 timings; 36 complete small-grid checks; 16 diagnostics; 15 standalone comparisons | Maximum-rank synchronized update-loop wall time; allocation, initialization, final retrieval, and startup excluded; diagnostic phase runs are separate |
| [Original four-GPU placement study](analysis/mpi_cuda/Wildfire_Placement_Analysis_20261209.md), [raw CSV](data/Wildfire_Placement_Raw_20261209.csv), and [summary CSV](data/Wildfire_Placement_Summary_20261209.csv) | [`921646c`](https://github.com/amulyasagi26/HPCProject/commit/921646cb63815817399a11468899b9d41be2ecfe) | Four Perlmutter A100-SXM4-40GB GPUs: one node versus two GPUs per node across two nodes; job 62947530 | 3 grids × 2 placements × 5 repetitions = 30 timings; 6 separate diagnostics with mappings and final-count checks | Maximum-rank update-loop wall time; startup, initialization, and final retrieval excluded; diagnostics are separately synchronized processes |
| [Separate 8192² placement follow-up](analysis/mpi_cuda/Wildfire_Placement_Repeat_Conclusion_20261209.md) | [`921646c`](https://github.com/amulyasagi26/HPCProject/commit/921646cb63815817399a11468899b9d41be2ecfe) | Four Perlmutter A100-SXM4-40GB GPUs under the two placement layouts; separate allocation/protocol | 10 fresh-process timings per placement = 20 valid timing records, following 2 logged warm-up processes | Maximum-rank update-loop wall time; both planned follow-up diagnostic logs and the completion marker are missing, so this is a valid timing subset rather than a completed protocol |

The original CPU placement measurements remain with the baseline record. The
`--cpu-time` sweep is preserved as a separate follow-up rather than merged with
the baseline, so instrumentation and ordinary run-to-run variation are not
silently conflated.

## Hardware cohorts and evidence limits

The **A100-SXM4-80GB** results are the standalone single-GPU baseline, sweep,
startup experiment, and CUDA profiles. The **A100-SXM4-40GB** results are the
MPI+CUDA scaling and placement experiments. Cross-cohort measurements are not
hardware-controlled speedup ratios; use the same-allocation standalone values
recorded by the MPI+CUDA studies where a 40 GB comparison is needed.

The original placement study is complete and retains all 30 timing records,
including its slow first observations, plus six diagnostic runs. Its 8192²
follow-up remains separate: all 20 timing records are valid and two warm-up logs
exist, but both planned follow-up diagnostic logs and its completion marker are
missing. The original diagnostics cannot prove the unlogged follow-up mappings
or phase behavior. Do not describe the complete follow-up protocol as finished.

## Runtime-check status

The linked archives record completed Perlmutter runtime evidence: CPU sample
profiles; 14 single-GPU full-grid correctness cases and 90 sweep timings; six
CUDA profiles; 27 correctness cases, 60 timings, and 12 diagnostics for the
1/2/4-GPU run; 36 correctness cases, 80 timings, and 16 diagnostics for the
1/2/4/8-GPU run; and the completed original placement checks. Small-case
correctness compares full grids. Large MPI diagnostics check final counts and
rank/GPU mappings, which is useful but is not a full-grid spatial comparison.

CUDA execution, Nsight profiling, Cray MPI, Slurm launches, and physical GPU
mapping checks are unavailable on the local Mac. Documentation integration can
check supplied hashes, CSV/image readability, links, and diff hygiene only.
Nothing in this update represents a fresh simulation, CUDA, MPI, or profiler
run.

## Directory map

- `analysis/cpu/`: CPU baseline and the separate occupancy diagnostic.
- `analysis/gpu/`: single-GPU 80 GB A100 and complete-process analyses.
- `analysis/mpi_cuda/`: 40 GB A100 scaling, placement, and follow-up analyses.
- `data/`: compact, versioned CSV summaries only.
- `figures/`: exported figures derived from the indexed compact results.
- `Wildfire_HPC_Measurement_Brief.md`: measurement plan and acceptance criteria.

Raw `results/` trees, archives, build directories, and profiler database formats
such as `.nsys-rep`, `.ncu-rep`, and SQLite are ignored and remain outside Git.
