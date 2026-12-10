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
| [Single-GPU CUDA analysis](analysis/gpu/Wildfire_GPU_Analysis_20261209.md), [compact CSV](data/Wildfire_GPU_Summary_20261209.csv), [CPU/GPU figure](figures/Wildfire_CPU_GPU_Comparison_20261209.png), and [timeline figure](figures/Wildfire_GPU_Timelines_20261209.png) | [`89444ac`](https://github.com/amulyasagi26/HPCProject/commit/89444ac) | Perlmutter GPU node nid200288; one NVIDIA A100-SXM4-80GB (81,920 MiB), UUID recorded in the analysis | 512², 1024², 2048², 4096²; 100 steps; 256×1×1 block; 5 process repetitions per size, 20 timed runs; 2 separate profiled executions | Separate synchronized upload, completed update loop, and download intervals; enclosing prepared-host-input-to-host-result interval excludes allocation, host initialization, result counting, and printing |
| [Complete-process serial/CUDA follow-up](analysis/gpu/Wildfire_Startup_Analysis_20261209.md) | [`89444ac`](https://github.com/amulyasagi26/HPCProject/commit/89444ac) | Same Perlmutter 80 GB A100 experiment allocation as the single-GPU analysis | Serial and CUDA at 512² and 4096²; 100 steps; 5 fresh-process repetitions for each of 4 groups, 20 measurements | External process wall time, from process invocation through exit; internal update-loop timing retained separately |

The original CPU placement measurements remain with the baseline record. The
`--cpu-time` sweep is preserved as a separate follow-up rather than merged with
the baseline, so instrumentation and ordinary run-to-run variation are not
silently conflated.

## A100 capacity cohorts and MPI/CUDA evidence gap

The 40 GB and 80 GB A100 cohorts are distinct experiments and must not be
combined. The supplied compact files in this repository contain measured data
only for the **A100-SXM4-80GB single-GPU** experiment listed above.

The staged analysis set did not contain a compact result for the **40 GB A100
MPI/CUDA placement experiment**, nor a compact result for its separate
follow-up. The follow-up diagnostic logs are also missing. Consequently this
index records those omissions instead of reconstructing rank placement,
hardware assignment, timings, or phase measurements from memory. The current
MPI/CUDA implementation source is available at
[`921646c`](https://github.com/amulyasagi26/HPCProject/commit/921646c), but source
availability is not evidence that either hardware experiment ran successfully.
Add the verified compact placement and follow-up analyses here when their source
archives and metadata are available; keep their 40 GB/80 GB identities explicit.

## Directory map

- `analysis/cpu/`: CPU baseline and the separate occupancy diagnostic.
- `analysis/gpu/`: single-GPU 80 GB A100 and complete-process analyses.
- `data/`: compact, versioned CSV summaries only.
- `figures/`: exported figures derived from the indexed compact results.
- `Wildfire_HPC_Measurement_Brief.md`: measurement plan and acceptance criteria.

Raw `results/` trees, archives, build directories, and profiler database formats
such as `.nsys-rep`, `.ncu-rep`, and SQLite are ignored and remain outside Git.
