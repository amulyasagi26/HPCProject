# Wildfire CPU baseline experiment log

## Run identity and measurement conditions

- Full run folder `20261209T201918Z-nid200074-job62928550-pid1522634-full`.
- Completed December 9, 2026 at 20:20:29 UTC, or 12:20:29 Pacific Standard Time.
- Perlmutter node `nid200074`, Slurm job `62928550`, one task.
- Git revision `c0255a56566353610deb0854e626e862f6b9dcbd`. The saved Git status contains only the untracked generated `build-perlmutter-gnu/` directory. No tracked source modifications are listed.
- AMD EPYC 7763. The node contains two sockets, each with 64 physical cores and two logical CPUs per core. The task's binding mask and all recorded OpenMP thread maps restrict this experiment to socket 0, cores 0–63. This is a one-socket scaling experiment on a two-socket node.
- Compiler `/opt/cray/pe/craype/2.7.36/bin/CC`, invoking GNU g++ 14.3.0. Release flags `-O3 -DNDEBUG`, with `-fopenmp` on the OpenMP executable.
- OpenMP uses static row scheduling, `OMP_DYNAMIC=false`, `OMP_PROC_BIND=close`, and `OMP_PLACES=cores`.
- Serial timings are bound with `taskset` to logical CPUs `0,128`, the same physical core used by the one-thread OpenMP case.
- Four grid sizes, 100 updates per run, five repetitions, serial plus seven OpenMP thread counts. The timed region covers updates and grid swaps. Initialization, final state counting, and printing occur outside that region. OpenMP team startup and the first update's observation writes are included.

## Archive and statistical checks

I read the uploaded archive directly. It preserves the initial failed quick run, the successful quick run, and the completed full run.

- All 160 expected full-run samples exist in `timings.csv` and in individual raw run files. Every configuration has repetitions 1 through 5.
- All 32 arithmetic means, sample standard deviations using denominator 4, and ratios of serial mean to tested mean reproduce the saved summaries within their printed precision.
- Requested and observed team sizes agree. Every saved timed OpenMP run reports the expected number of distinct core places. All recorded processor IDs map to socket 0 in `node.txt`.
- All timed runs report the expected final state counts. For these open layouts after 100 steps, burning = 400, burned = 19,801, non-burnable = 0, and vegetation = L² − 20,201.
- The full correctness cases compare complete serial and 64-thread OpenMP grids for 5×5 open ground, 5×5 firebreak, and 129×129 open ground. All pass.
- Compiler metadata, CMake cache and build log, modules, Slurm environment, source revision, placement records, and a completion marker are present.

## Best measured configuration for each grid

Times below are milliseconds. The uncertainty column is the sample standard deviation across the five runs. The best configuration is selected by the smallest observed mean.

| Grid | Serial mean (ms) | Best measured threads | OpenMP mean ± sample SD (ms) | Speedup vs serial |
| --- | ---: | ---: | ---: | ---: |
| 512 × 512 | 44.611 | 16 | 7.627 ± 0.197 | 5.85× |
| 1,024 × 1,024 | 169.556 | 32 | 15.350 ± 0.148 | 11.05× |
| 2,048 × 2,048 | 657.550 | 32 | 34.547 ± 0.319 | 19.03× |
| 4,096 × 4,096 | 2960.896 | 64 | 85.862 ± 0.484 | 34.48× |

## Scaling observations

- At 512×512, 16 threads give the lowest mean of 7.627 ms. The 64-thread mean is 18.836 ms, about 2.47 times as long. Adding threads beyond 16 increases elapsed time for this workload.
- At 1024×1024, 32 threads give the lowest mean of 15.350 ms. At 64 threads the mean rises to 24.140 ms, approximately 57% higher. The 64-thread sample SD is 2.904 ms, or 12.0% of its mean. Preserve all five samples and investigate the variation before generalizing this configuration.
- At 2048×2048, the 32-thread and 64-thread means are 34.547 ms and 35.148 ms. The difference is about 1.7%, and the 64-thread sample SD is 0.711 ms. Treat this as a plateau in this experiment. Additional runs would be needed to establish a small ordering between those two choices.
- At 4096×4096, 64 threads give the lowest measured mean of 85.862 ms and 34.48× speedup relative to the 2.961 s serial baseline. Doubling threads from 32 to 64 yields about 1.38× additional speedup. The 64-thread sample SD is 0.484 ms, or 0.56% of its mean.
- At 4096×4096, OpenMP scaling relative to its own one-thread mean is approximately 35.48×. Dividing by 64 gives about 55.4% parallel efficiency. Keep this baseline distinct from the serial-C++ speedup.
- The one-thread OpenMP executable takes longer than serial in all four cases. This directly measures the cost difference between the two builds and their execution paths in this experiment.

## Interpretation and remaining measurements

The observed useful thread count increases with workload size. The implementation creates a parallel region at each update and completes the work before swapping grids. Thread team startup, synchronization, available work per thread, and memory access behavior are candidate explanations for the scaling curves. These timing records establish the curves but do not identify each cause's contribution.

The task uses a single socket throughout the sweep. The results therefore cannot be attributed to adding a second socket at 64 threads. Exact memory placement and bandwidth were not measured. A high or saturated memory bandwidth claim would require matching measurements for this socket and workload.

The archive contains `not_requested` for process CPU time and average logical CPU occupancy in every full-run timing row. There are no sampled CPU activity timelines or GPU traces. Actual CPU idle time, activity peaks, and the cause of the 1024×1024 variation remain unmeasured.

Five sequential repeats describe variability within this allocation. A repeat on another allocation would help test reproducibility if a later claim depends on a small difference. Workload composition also changes with L because the same ignition and 100 steps affect the same number of cells in increasingly large grids.

## Recorded build issue and recovery

The first quick run selected `/usr/bin/c++` and failed because its C++ standard library could not supply `<charconv>`. The successful quick run and full run used the GNU programming environment, `CXX=CC`, and the separate `build-perlmutter-gnu` CMake directory. Keep that directory and compiler selection for subsequent comparable runs.

## Next diagnostic checkpoint

Collect the script's `--cpu-time` run using the same compiler, build, binding, sizes, and thread counts. Retain it in its own generated results folder and label it as diagnostic. The CPU/wall ratio measures average process CPU occupancy and can include active waiting. Further activity tracing would be needed to identify the time and duration of idle intervals or peaks.

## Evidence paths within the uploaded archive

All full-run references use the run folder identified above beneath `results/`. The timing and metadata sources are `timings.csv`, `averages.csv`, `raw-results.txt`, the 160 per-run logs, `thread-teams.csv`, `thread-placement.csv`, `serial-placement.txt`, `node.txt`, `compiler.txt`, `build.log`, `CMakeCache.txt`, `modules.txt`, `allocation.txt`, `source-revision.txt`, `correctness/`, and `completed.txt`.
