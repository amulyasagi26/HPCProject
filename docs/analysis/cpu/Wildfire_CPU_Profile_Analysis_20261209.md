# Wildfire CPU profile analysis

## Evidence and capture conditions

Three Nsight Systems reports, their SQLite exports, raw program logs, the environment check, and a small-grid allocation note were received in `wildfire_cpu_profiles_20261209.tar.gz`. All three SQLite integrity checks pass.

The profiler is NVIDIA Nsight Systems 2026.2.1.210. Collection requests OS runtime tracing, process-tree CPU samples and context switches, and DWARF backtraces. Each application runs 100 steps with the same OpenMP binding and dynamic-team settings as the earlier experiments. The 4096×4096 / 64-thread capture was collected at 12:42:17 PST in the earlier allocation 62928550. The 512×512 / 16- and 64-thread captures were collected at 12:50:16 and 12:50:20 PST in allocation 62929401. Both allocations used node nid200074. Preserve these allocation differences in any comparison.

## What the samples show

The table groups samples by their innermost recorded frame. Cell-update samples resolve to `advance_one_step`. OpenMP runtime samples have their innermost frame in `libgomp.so`. Percentages use every CPU sample in the capture as the denominator. Other samples account for the remaining share.

| Grid side / threads | CPU samples | Cell-update samples | OpenMP runtime samples | pthread_create calls | Summed pthread_create time (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 512 / 16 | 201 | 21.9% | 68.7% | 15 | 9.40 |
| 512 / 64 | 635 | 9.0% | 86.6% | 63 | 52.65 |
| 4096 / 64 | 6,832 | 52.4% | 47.0% | 63 | 39.83 |

These are whole-capture sample distributions. The capture includes startup, initialization, updates, printing, runtime activity, and exit. The update timer has no trace marker, so the exact update window cannot be isolated from timestamps alone. Treat the percentages as sampled execution locations, with the hardware sampling trigger recorded as CPU cycles at period 3,530,480. They do not directly quantify update-loop wall time or useful-work efficiency.

The small-grid captures have a greater share of samples in the OpenMP runtime, and the large-grid capture has a greater share in cell updates. This supports runtime cost as a contributor to poor small-grid scaling. The evidence does not determine a unique cause for every slowdown.

## Worker startup and the timed interval

The 16-thread process records 15 pthread_create calls totaling 9.401 ms. The 64-thread small-grid process records 63 calls totaling 52.647 ms. The 64-thread large-grid process records 63 calls totaling 39.834 ms. All creation calls in each capture are recorded on one thread. The program first enters an OpenMP update region inside its timer, so initial worker startup contributes to the measured run.

The count is consistent with one initial worker team and reuse over the 100 parallel update regions. The traces provide no evidence for creating a fresh set of operating-system threads at every step.

The recorded pthread_create durations occur under instrumentation. They include effects of the tracing environment, so preserve the original unprofiled timings as the performance baseline.

## Timings under profiling

| Configuration | Original baseline mean (ms) | Single profiled update interval (ms) |
| --- | ---: | ---: |
| 512×512 / 16 threads | 7.627 | 13.719 |
| 512×512 / 64 threads | 18.836 | 56.581 |
| 4096×4096 / 64 threads | 85.862 | 149.268 |

The profiled small-grid 64-thread case is especially perturbed. Differences between these captures and the baseline can include both instrumentation effects and run variation. Avoid substituting them for the five-run baseline averages.

## Sampling and scheduling limits

The exports contain 201, 635, and 6,832 CPU samples and 1,124, 466, and 1,072 scheduling event records for the 512/16, 512/64, and 4096/64 cases respectively. The scheduling tables include profiler helper threads as well as the application. A total over that table alone would therefore not be a valid measure of application CPU occupancy.

The profiler diagnostics warn that kernel IP/backtrace collection is restricted by perf paranoid level 2. User-space CPU samples and scheduling records are present. Several OpenMP runtime symbols resolve only to addresses, and some backtraces are broken. The current data identifies runtime execution but does not isolate an exact barrier, spin-wait, or scheduling-delay contribution.

No update-window markers or per-step markers are present. The plotted timestamps start at the first recorded application pthread_create call and end at the last sample. They show sample locations and the span of worker-creation calls. Blank intervals between CPU samples do not establish that a CPU or thread was idle. Scheduler-based running/off-CPU intervals would require filtering target thread identities and treating incomplete boundary intervals explicitly.

## Interpretation for the project

Both unprofiled sweeps show small-grid scaling getting worse beyond the best thread count, while the largest grid benefits through 64 threads. The process CPU-time diagnostics show rising resource cost for the small-grid 64-thread case. These profiles add evidence that worker startup and OpenMP runtime execution matter, particularly for the short workloads.

We can discuss this measured relationship between workload size, parallel runtime cost, and time to solution. Exact idle fractions, peak utilization during the update window, cache effects, and bandwidth saturation remain unestablished. If exact phase timings become necessary, add optional trace markers around initialization, the update loop, and output in the local IDE, then collect narrowly targeted traces.

The environment and node details establish the CPU platform. GPU behavior remains a subsequent measurement stage after the CUDA implementation is available.
