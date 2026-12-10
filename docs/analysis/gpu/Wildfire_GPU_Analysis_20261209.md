# Wildfire CUDA 80 GB A100 experiment and CPU comparison

## Experiment identity

- Run folder `gpu-20261210T030512Z-job62943205`, begun December 10, 2026 at 03:05:12 UTC (December 9 at 19:05:12 PST).
- Perlmutter node nid200288, allocation 62943205, one assigned NVIDIA A100-SXM4-80GB. Device UUID `GPU-ed0ddf8c-b74b-28cc-b128-a76373c24e48`; framebuffer capacity 81,920 MiB; driver 580.196.11.
- The saved allocation environment resolves the account as `m3930_g`. The task has eight logical CPUs, `CUDA_VISIBLE_DEVICES=0`, and one GPU. Record the actual environment when reproducing the run.
- Source `89444ac2ab74a205276d89fbba7b3f30d284572c`, including the checked synchronization after upload. Saved Git status lists generated build/export files and no tracked source edits.
- GNU C++ 14.3.0 through the CC wrapper for CPU; nvcc 13.2.78 with `/usr/bin/g++-14` for CUDA host compilation. Release flags `-O3 -DNDEBUG`, CUDA architecture 80.
- Fixed block dimensions 256×1×1. One thread handles one cell, one kernel executes each step, two device buffers swap pointers, and each run has one initial upload and one final download.
- Five separate process invocations at each grid size with 100 steps, followed by two separate traced invocations. Nsight Systems 2026.2.1 traces CUDA activity through CUPTI software instrumentation.

## Data checks

All 20 expected timing files are present, with repetitions 1–5 for each of 512, 1024, 2048, and 4096. Each run reports the expected GPU, block dimensions, steps, and final state totals. All timing fields are positive, `elapsed_seconds` equals `update_loop_seconds`, and the phase sums agree with the enclosing host-result interval within printed precision.

The validation log contains four passes for zero steps, open terrain, a firebreak, and the 129×129 partial-block case. The validation script compares complete grids, then removes its temporary grid files. The pass log is preserved. The archive also retains configure/build logs, CMake cache, compiler and Slurm metadata, GPU hardware information, and a completion marker.

Both SQLite exports pass integrity checks. Each trace has 100 uniquely correlated kernel launches and two copies of the expected grid size, ordered as host-to-device, kernels, and device-to-host. The diagnostics contain informational events and identify software-instrumented CUDA tracing.

## CPU and GPU timing comparison

Values are milliseconds, shown as mean ± sample standard deviation across five runs. CPU baseline references the original full CPU sweep on nid200074, revision c0255a5. The later CUDA commits add a separate implementation and leave the CPU update implementation unchanged. This is a measured comparison between a CPU node and a GPU node under their recorded allocations.

| Grid | GPU updates (ms) | GPU prepared host input to result (ms) | Best CPU threads | Update speedup vs best CPU | Speedup including GPU transfers |
| --- | ---: | ---: | ---: | ---: | ---: |
| 512×512 | 0.612 ± 0.007 | 0.706 ± 0.009 | 16 | 12.46× | 10.81× |
| 1,024×1,024 | 1.139 ± 0.008 | 1.406 ± 0.015 | 32 | 13.47× | 10.91× |
| 2,048×2,048 | 3.295 ± 0.010 | 4.096 ± 0.018 | 32 | 10.49× | 8.44× |
| 4,096×4,096 | 15.810 ± 0.004 | 18.453 ± 0.051 | 64 | 5.43× | 4.65× |

GPU update speedups relative to serial C++ are 72.88×, 148.84×, 199.58×, and 187.27× for increasing grid size. The best measured OpenMP configuration is the more demanding CPU comparison. The summary CSV records both baselines and all units.

The GPU update region includes host kernel launches, pointer swaps, and the final synchronization. The upload completion wait occurs before it starts. The prepared host-input-to-result region includes upload, updates, and download, with buffers allocated beforehand. CPU input and result grids reside in host memory, so the existing CPU update time supplies its prepared-buffer comparison. Counting and printing are excluded on both paths.

GPU device allocation, CUDA context initialization, host initialization, cleanup, and output are outside the reported host-result interval. The CPU baseline includes first OpenMP worker-team startup in its timed update loop. These initialization choices are part of the experimental definition. Full-process startup performance requires a separate end-to-end measurement.

## GPU workload scaling and transfer cost

Across increasing grid sizes, average uploads take 0.054, 0.147, 0.410, and 1.315 ms, and downloads take 0.039, 0.120, 0.390, and 1.328 ms. Upload and download together account for approximately 13.2%, 19.0%, 19.6%, and 14.3% of the prepared host-result interval.

Cell-update throughput, computed as L² × 100 divided by the mean update time, is approximately 42.8, 92.0, 127.3, and 106.1 billion cell updates per second. The highest observed throughput among these four configurations is at 2048×2048. The largest grid has more work but lower throughput per cell. Counter measurements would be required to assign that change to bandwidth, caching, instruction execution, or another cause.

At 4096×4096 the two device arrays use 32 MiB in total, excluding context and runtime allocations. Capacity, memory bandwidth, kernel activity, and SM utilization are separate measurements. This experiment has no measured percentage of peak hardware bandwidth or SM throughput.

## GPU timeline measurements

These rows describe the two profiled runs. The kernel-active fraction is the union of recorded kernel intervals divided by the interval from first kernel start to last kernel completion. These kernels use one stream and do not overlap, so summing their durations gives that union. It excludes transfers, initial launch setup, and post-kernel synchronization. It is an application timeline metric.

| Grid | Sum of kernel durations (ms) | First-to-last kernel span (ms) | Kernel-active share | Largest between-kernel gap (µs) |
| --- | ---: | ---: | ---: | ---: |
| 512×512 | 0.430848 | 0.543264 | 79.31% | 5.184 |
| 4,096×4,096 | 16.398091 | 16.498603 | 99.39% | 1.184 |

The 512 profile has 0.112416 ms of gaps between its 100 kernels. Its longest gap, 5.184 µs, follows the first kernel. The mean kernel duration is 4.308 µs. The longest kernel lasts 5.120 µs and is the first step. With such short kernels, launch pacing is a plausible contributor to the visible gaps.

The 4096 profile has 0.100512 ms of between-kernel gaps across a much longer kernel sequence. Its longest gap, 1.184 µs, follows step 88. The mean kernel duration is 163.981 µs and the longest is 164.704 µs at step 49. Individual gap and duration extrema are observations under profiling. Their precise causes were not measured.

There is an additional gap from completion of the GPU upload to the start of the first kernel of about 139.4 µs at 512 and 143.6 µs at 4096. The first cudaLaunchKernel call takes about 71 µs in each trace, alongside initial library/kernel setup activity. These records support initial launch setup as part of the host work preceding the first kernel. The code has no explicit phase marker allowing every nanosecond of that gap to be attributed.

For the large profile, the host's final cudaDeviceSynchronize spans approximately 16.118 ms while the GPU executes the queued kernel sequence. This host wait overlaps productive GPU execution. It is important to distinguish waiting on the host from a gap in GPU work when describing the timeline.

The initial upload and final download do not overlap the kernel sequence in either trace. Copy durations on the device timeline differ from host-clock copy intervals because host staging, API work, and completion waits contribute to the latter.

## Startup and profiling effects

The profiled update intervals are 0.680 ms at 512 and 16.640 ms at 4096, compared with unprofiled means of 0.612 ms and 15.810 ms. Preserve the five-run timings as the performance baseline. The trace's kernel intervals and launch gaps describe the instrumented executions.

CUDA allocation calls in the full traces total approximately 158.8 ms for the small profile and 271.0 ms for the large profile, before the reported upload/update/download region. They can include context initialization and instrumentation effects. These traces demonstrate that startup can exceed the short steady update interval, but do not establish unprofiled full-process latency.

## Limits and next checkpoint

The completed CPU and GPU sweeps establish correctness, repeatable timing statistics within their allocations, CPU scaling, average process CPU use, and GPU kernel/transfer sequencing. Each GPU configuration has five repetitions within one allocation. This experiment scales workload on one GPU, and does not measure scaling across multiple GPUs. Device activity peaks and gaps are visible through application kernel intervals. SM occupancy, achieved bandwidth, power trends, and utilization counters were not collected.

If the project needs a complete startup-to-exit comparison, collect a short external wall-clock sweep with the serial and CUDA executables on the GPU node and label it as a separate experiment. The existing CPU-node OpenMP results should retain their original environment and timing definition.

## Saved evidence

Source archive `wildfire_gpu_results_job62943205.tar.gz`, folder `gpu-20261210T030512Z-job62943205`, contains the 20 `cuda-size*-repeat*.txt` files, `validation.log`, `environment.txt`, `gpu-hardware.txt`, `CMakeCache.txt`, `configure.log`, `build.log`, `completed.txt`, and `profiles/` containing the original reports, exported SQLite files, profiler version, and profiled stdout.
