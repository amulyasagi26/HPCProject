# Wildfire CUDA final profile analysis

## Provenance and scope

Source: gpu-final-profiles-20261210T043214Z; archive wildfire_gpu_final_profiles.tar.gz.
GPU: NVIDIA A100-SXM4-80GB; source commit 1ee5cce7e01611616916b0776855260ed42d34a8. Six separate processes, 100 steps each, one trace per configuration. The two CUDA device buffers persist across steps; no per-step host/device transfers were observed. The uploaded source status records untracked build and SQLite files, with no tracked source changes listed.

All six SQLite quick checks passed. Each trace has exactly 100 kernels, one host-to-device copy, one device-to-host copy, and the requested block dimensions. Each copy transfers size² bytes. Two allocations and two deallocations balance to zero; traced device allocation peaks match two size²-byte grids. These checks validate the traces, not additional full-grid correctness comparisons. The separate benchmark archive contains 14 passing correctness cases.

## Timeline measurements

| Grid / block | Kernel sum (ms) | First-to-last kernel window (ms) | Gaps (ms) | Kernel-active fraction of window | Traced allocation peak |
|---|---:|---:|---:|---:|---:|
| 512² / 128 | 0.468991 | 0.587358 | 0.118367 | 79.848% | 0.5 MiB |
| 512² / 512 | 0.423135 | 0.529471 | 0.106336 | 79.917% | 0.5 MiB |
| 2048² / 256 | 3.367097 | 3.467289 | 0.100192 | 97.110% | 8 MiB |
| 2048² / 512 | 3.397752 | 3.505048 | 0.107296 | 96.939% | 8 MiB |
| 16384² / 128 | 270.743921 | 270.852497 | 0.108576 | 99.960% | 512 MiB |
| 16384² / 512 | 259.062744 | 259.171448 | 0.108704 | 99.958% | 512 MiB |

Definition: kernel sum is the sum of traced GPU kernel durations. Kernels do not overlap in these captures. Window is first kernel start through last kernel end; gaps = window minus kernel sum. The fraction is kernel-active timeline coverage for this process, not SM utilization, occupancy, or a percentage of hardware peak. It excludes startup and copies. Other workloads on a shared node/GPU are not characterized.

## What the traces support

- Small-grid launch gaps matter: at 512², gaps total about 0.106–0.118 ms and account for approximately 20% of the first-to-last kernel window. This is consistent with per-step launch/scheduling overhead being more visible when kernels are short; the precise cause of each gap is not proven.
- Large-grid kernels dominate the update window: at 16384² the gaps total about 0.109 ms across 99 intervals, while kernels occupy more than 99.95% of that window. Increasing problem size makes fixed overhead relatively smaller.
- Block-size trends agree directionally with the unprofiled sweep: 512 beats 128 at 512² and 16384²; 256 beats 512 at 2048². Each profile is one observation, so use the five-repetition unprofiled sweep for quantitative rankings and variability. The trace does not determine whether cache behavior, memory access, scheduling, or another hardware effect caused the difference.
- All kernels report 16 registers per thread and no user static/dynamic shared memory. Those launch descriptors alone do not establish achieved occupancy or utilization.
- Device-memory footprint grows with grid area: two one-byte-per-cell buffers peak at 0.5 MiB (512²), 8 MiB (2048²), and 512 MiB (16384²). These are traced application allocations, not total driver/context memory or total shared-GPU usage.

## Startup and transfer accounting

| Grid / block | cudaMalloc API sum (ms) | GPU upload (ms) | GPU download (ms) | Profiled update wall (ms) | Profiled upload-through-download wall (ms) |
|---|---:|---:|---:|---:|---:|
| 512² / 128 | 177.422 | 0.011904 | 0.011904 | 0.717948 | 0.830666 |
| 512² / 512 | 275.218 | 0.011871 | 0.012032 | 0.663032 | 0.774899 |
| 2048² / 256 | 245.201 | 0.296992 | 0.272735 | 3.610290 | 4.395260 |
| 2048² / 512 | 241.170 | 0.299743 | 0.276032 | 3.639870 | 4.420800 |
| 16384² / 128 | 246.625 | 19.510490 | 25.535566 | 271.003000 | 316.325000 |
| 16384² / 512 | 244.373 | 19.455897 | 23.878864 | 259.320000 | 302.893000 |

The two cudaMalloc calls together occupy approximately 177–275 ms per profiled process. First-use CUDA initialization and profiler overhead may be included inside these API calls; do not interpret this as pure allocation cost or normal steady-state performance. These calls occur before the upload/update/download timing region in the implementation. This explains why that reported region cannot represent fresh-process end-to-end latency; existing external process-timing experiments address that separate question.

GPU copy duration and host-observed copy duration are different measurements. Host timing may include staging, synchronization and API overhead. Do not add CPU synchronization API duration to kernel duration: these intervals can overlap in wall time. A long cudaDeviceSynchronize call usually includes waiting for outstanding work and is not by itself evidence of wasted GPU time.

## Limits and completion

No SM-activity counters, power time series, achieved device-memory bandwidth, or hardware peak efficiency were collected in these six traces. No hardware bottleneck is conclusively identified. The time of traced allocation peaks is after the second allocation and before the first free; the buffers remain allocated throughout the update loop. GPU kernel gaps are observed only for this process.

The core single-node CPU/OpenMP and single-GPU CUDA measurement set is now collected: correctness, repeated scaling measurements, affinity/team diagnostics, startup timing, block-size comparisons, CUDA timelines and traced allocation peaks. More compute is optional unless an assignment requirement calls for further experiments. Remaining work is to integrate code documentation, checked data and figures into the final project deliverables. No extra CUDA optimization is required by the evidence collected here.
