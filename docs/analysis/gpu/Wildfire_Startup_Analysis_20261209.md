# Wildfire 80 GB A100 complete-process timing experiment

## Conditions and validation

The uploaded archive `wildfire_startup_job62943205.tar.gz` contains 20 measurements, with five repetitions each of serial and CUDA at grid sizes 512 and 4096. Every run executes 100 steps. All four groups have repetitions 1 through 5 and contain external process-wall-time fields.

Environment record was captured December 10, 2026 at 03:20:42 UTC (December 9 at 19:20:42 PST) on Perlmutter nid200288, allocation 62943205. Source revision is `89444ac2ab74a205276d89fbba7b3f30d284572c`. CUDA_VISIBLE_DEVICES is 0. Both executables are the existing Release builds in `build-cuda-gnu` on the GPU node. This experiment uses the serial CPU executable for its CPU comparison.

Bash's time keyword measures the whole executable invocation, including library/runtime startup, allocation, initialization, updates, result counting, printing, cleanup, and process exit. The original internal update timer remains in each raw log. The external wall-clock output has millisecond precision. Values below are arithmetic mean ± sample standard deviation across five runs.

## Results

| Grid | Serial complete process (ms) | CUDA complete process (ms) | Serial internal updates (ms) | CUDA internal updates (ms) |
| --- | ---: | ---: | ---: | ---: |
| 512×512 | 59.0 ± 4.6 | 505.0 ± 27.2 | 41.445 | 0.608 |
| 4096×4096 | 3035.0 ± 7.0 | 558.0 ± 49.2 | 2977.408 | 15.804 |

The five external CUDA times are 493, 482, 498, 552, and 500 ms for 512, and 547, 507, 553, 543, and 640 ms for 4096. Keep all samples, including the slower values.

## Interpretation

For a fresh executable invocation at 512×512, CUDA takes approximately 8.56 times the complete-process runtime of serial. Its fast update loop does not offset the surrounding work at this size. At 4096×4096, the complete CUDA process is approximately 5.44 times faster than the complete serial process. These two observations show that the answer depends on workload size and timing boundary. They do not identify an exact crossover grid size.

The original prepared-buffer GPU measurements remain valid for their stated upload/update/download interval. Their comparison with the earlier best OpenMP times answers a different experimental question from this fresh-process serial/CUDA comparison. Whole-process OpenMP timings were not collected here.

Subtracting the internal update mean from the complete-process mean leaves approximately 504 ms outside updates for the small CUDA case and 542 ms for the large one. This remainder combines many operations and cannot be labeled solely as CUDA initialization. The earlier traces directly show costly allocation/setup calls, but the unprofiled experiment does not time each startup component separately.

The different cases are sequential fresh-process runs within one allocation. The measurements establish these observations for this platform and configuration. They do not establish behavior for a long-lived application that reuses one initialized CUDA context.

## Project use

Present three clearly named timing boundaries in the final analysis: updates, prepared host input to host result including transfers, and complete process invocation. Retain the CPU and GPU platform details and baseline identity on each comparison. The next controlled GPU experiments can vary block size and workload size while preserving the original timing fields and raw evidence.
