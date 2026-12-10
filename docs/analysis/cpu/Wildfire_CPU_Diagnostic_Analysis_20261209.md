# Wildfire CPU diagnostic experiment log

## Run identity and controls

The diagnostic archive contains run `20261209T202912Z-nid200074-job62928550-pid1527614-full`, completed December 9, 2026 at 20:30:25 UTC (12:30:25 PST). It used Slurm allocation 62928550 on nid200074 and source revision `c0255a56566353610deb0854e626e862f6b9dcbd`. The recorded Git status lists only the generated, untracked build directory.

The same GNU compiler build directory, serial core binding, OpenMP settings, grid sizes, 100 steps, five repeats, and 1–64 thread sweep were used as in the baseline. The diagnostic adds `--cpu-time`. Save its results separately from the baseline. All configurations ran within the same allocation as the baseline, so this is a second sweep within one allocation.

## Validation

- All 160 timing samples and all 32 summary configurations are present, with repetitions 1–5 for each configuration.
- All means and sample standard deviations were independently recomputed from the timing samples and agree with the saved values within printed precision. All speedups match the ratio of the corresponding serial mean to tested mean.
- All 160 rows contain numeric process CPU times and CPU/wall ratios. Recalculation of those ratios agrees within printed precision.
- The saved thread team checks confirm the requested 1, 2, 4, 8, 16, 32, and 64 threads on the corresponding number of distinct core places. Serial affinity is again verified on processors 0 and 128, one physical core.

## Meaning of the CPU diagnostic

The code reads process CPU time around the repeated update loop. Process CPU seconds accumulate execution time from all process threads. Elapsed wall seconds measure how long the update interval takes. Their ratio describes the average number of CPUs occupied by the process over that interval. A ratio of 2 is consistent with two CPUs executing for most of the interval.

The ratio can include OpenMP runtime work and active waiting. It does not identify the fraction of time spent on useful cell updates. It also does not show when particular threads became idle, utilization peaks, memory bandwidth, or cache misses. Those questions require additional activity or counter measurements.

## Measurements at 64 threads

Wall times are means ± sample standard deviation across five repetitions. CPU seconds are means. The final column is the arithmetic mean of the five individual CPU/wall ratios.

| Grid | Wall time (ms) | Process CPU seconds | Mean CPU/wall ratio |
| --- | ---: | ---: | ---: |
| 512×512 | 18.775 ± 0.320 | 0.3554 | 18.89 |
| 1,024×1,024 | 23.131 ± 2.365 | 0.5659 | 24.63 |
| 2,048×2,048 | 34.984 ± 0.161 | 1.3639 | 38.98 |
| 4,096×4,096 | 87.584 ± 0.762 | 4.7192 | 53.88 |

Serial ratios range from 0.9982 to 0.9998 across the four grid sizes. The one-thread OpenMP ratios are also approximately 1. Larger grids keep more aggregate CPU execution active at the same 64-thread setting.

## Scaling and CPU cost together

At 512×512, 16 threads average 7.619 ms and 0.0682 process CPU seconds. At 64 threads the mean rises to 18.775 ms and 0.3554 process CPU seconds. Thus, quadrupling the threads increases elapsed time by about 2.46 times and total CPU execution by about 5.21 times. This demonstrates higher resource cost with worse time to solution for that configuration. The exact shares due to team startup, runtime work, waiting, and cell computation remain unmeasured.

At 4096×4096, 32 threads average 116.428 ms and 3.5459 process CPU seconds. At 64 threads the time falls to 87.584 ms and process CPU time rises to 4.7192 seconds. Doubling threads reduces elapsed time by about 24.8% while increasing total CPU execution by about 33.1%. Record both measures when discussing whether more threads are beneficial.

The fastest measured thread counts repeat the baseline pattern: 16, 32, 32, and 64 as grid side increases through 512, 1024, 2048, and 4096. At 2048, the 32-to-64 comparison remains a plateau, with less than 1% change in mean time in this diagnostic sweep.

## Timing variability

The 1024×1024, 64-thread configuration remains variable. Its mean is 23.131 ms, sample SD is 2.365 ms (about 10.2% of the mean), and individual elapsed times are 22.0911, 21.8704, 27.3533, 22.2912, and 22.0471 ms. Preserve the slower sample. The current data does not establish what caused it.

The 64-thread diagnostic means differ from their baseline counterparts by approximately −0.3%, −4.2%, −0.5%, and +2.0% across increasing grid sizes. The largest grid gives 33.95× speedup relative to its diagnostic serial mean, compared with 34.48× in the baseline. These are separate observed sweeps. Their differences cannot be assigned entirely to instrumentation overhead because normal run variation is also present.

## What is documented and what remains

The two archives now preserve correctness, compiler and build settings, topology, actual thread placement, raw timing values, variability, serial speedup, and average process CPU occupancy. The CPU scaling pattern is supported by both sweeps.

Actual CPU idle intervals and peaks, bandwidth saturation, and cache behavior remain unmeasured. GPU behavior remains a later stage requiring the CUDA implementation and traces. For a focused CPU trace, target the 512×512 cases at 16 and 64 threads and the 4096×4096 case at 64 threads, keeping profiling results separate from the timing baseline.

## Evidence

Use `timings.csv`, `averages.csv`, the individual raw run logs, `thread-teams.csv`, `serial-placement.txt`, `source-revision.txt`, `node.txt`, `compiler.txt`, `CMakeCache.txt`, `build.log`, `modules.txt`, and `completed.txt` under the diagnostic run folder. Compare with baseline folder `20261209T201918Z-nid200074-job62928550-pid1522634-full` in the earlier results archive.
