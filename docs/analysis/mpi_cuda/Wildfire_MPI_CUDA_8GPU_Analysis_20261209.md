# Wildfire MPI + CUDA: verified eight-GPU scaling study

## Provenance

Archive: wildfire_mpi_cuda_8gpu_results.tar.gz. Source commit: 921646cb63815817399a11468899b9d41be2ecfe. Job 62946710, allocation nid001001 and nid003280. Eight NVIDIA A100-SXM4-40GB GPUs, four per node. Full run 2026-12-10 06:05:47–06:13:56 UTC (December 9, 22:05:47–22:13:56 PST). 500 steps and five repetitions per performance configuration. The 1/2/4 controls and 8-GPU cases are from the same allocation.

## Integrity and correctness checks

- Completion status is completed with 80 distributed timing rows, 16 configurations, 15 separate single-GPU comparisons, and 16 separate diagnostic cases. Every configuration contains repetitions 1–5 exactly once. All reported distributed means and sample standard deviations were independently recomputed and matched.
- All 36 small-grid square/rectangular/firebreak correctness checks passed for ranks 1,2,4,8. These compare complete small grids, not just counts.
- Every diagnostic has all expected rank mappings, distinct per-node GPU UUIDs and contiguous row ownership covering the whole grid. Each 8-rank diagnostic has exactly two hostnames with four ranks per node.
- All 16 diagnostic final-count sums match the expected 500-step unconstrained central ignition: burning=2000, burned=499001, nonburnable=0, vegetation=rows×columns−501001. These count checks supplement the small-grid comparisons but do not prove the full spatial arrangement for large grids. They apply to separate diagnostic processes; normal performance runs do not download/validate final full grids.

## Strong scaling

Fixed global problem, maximum-rank update-loop wall time. Speedup S(p)=T(1)/T(p); efficiency E(p)=S(p)/p. The baseline is the same MPI+CUDA implementation at one rank. Times exclude allocation, initialization, final retrieval and program startup.

| Grid | GPUs | Mean ± sample SD (s) | Speedup | Efficiency | GPU-seconds |
|---|---:|---:|---:|---:|---:|
| 8192² | 1 | 0.322434 ± 0.000153 | 1.000× | 100.00% | 0.3224 |
| 8192² | 2 | 0.176703 ± 0.000902 | 1.825× | 91.24% | 0.3534 |
| 8192² | 4 | 0.113620 ± 0.000942 | 2.838× | 70.95% | 0.4545 |
| 8192² | 8 | 0.064479 ± 0.000591 | 5.001× | 62.51% | 0.5158 |
| 16384² | 1 | 1.294380 ± 0.000827 | 1.000× | 100.00% | 1.2944 |
| 16384² | 2 | 0.665500 ± 0.001156 | 1.945× | 97.25% | 1.3310 |
| 16384² | 4 | 0.359965 ± 0.000685 | 3.596× | 89.90% | 1.4399 |
| 16384² | 8 | 0.198339 ± 0.000876 | 6.526× | 81.58% | 1.5867 |
| 32768² | 1 | 5.203898 ± 0.004015 | 1.000× | 100.00% | 5.2039 |
| 32768² | 2 | 2.623056 ± 0.003104 | 1.984× | 99.20% | 5.2461 |
| 32768² | 4 | 1.345372 ± 0.001947 | 3.868× | 96.70% | 5.3815 |
| 32768² | 8 | 0.695970 ± 0.001182 | 7.477× | 93.46% | 5.5678 |

GPU-seconds = GPU count × update-loop time. This is a resource-time proxy, not measured energy or scheduler billing. The 32768² case falls from 5.203898 s to 0.695970 s: 7.477× speedup at 8 GPUs, 93.46% efficiency. Four to eight GPUs reduces that runtime by about 48.3%. At 8192², eight-GPU efficiency is only about 62.5%; extra resources still shorten runtime, but less efficiently.

## Weak scaling

Each GPU owns 4096 × 16384 cells. Global rows increase with GPU count. Weak efficiency = T(1)/T(p); this is not the strong-scaling speedup formula applied to fixed global work.

| GPUs | Global grid | Mean ± sample SD (s) | Weak efficiency |
|---|---|---:|---:|
| 1 | 4096 × 16384 | 0.324962 ± 0.000289 | 100.00% |
| 2 | 8192 × 16384 | 0.341663 ± 0.000655 | 95.11% |
| 4 | 16384 × 16384 | 0.359626 ± 0.001403 | 90.36% |
| 8 | 32768 × 16384 | 0.361668 ± 0.000967 | 89.85% |

Runtime rises from 0.324962 s at one GPU to 0.361668 s at eight: about 11.3% more time for 8× the cells, yielding 89.85% weak-scaling efficiency. Four-to-eight runtime rises only about 0.57% in these means. The decomposition uses row strips and a fixed column count, so this result describes that particular communication/work geometry.

## Communication and workload evidence

- At 32768², separate diagnostic maximum compute time drops from 1.30535 s at four ranks to 0.657264 s at eight, while maximum MPI exchange time changes from 0.0281155 s to 0.0327297 s. This supports the observation that computation dominates at this size.
- At 8192²/eight ranks, diagnostic max compute is 0.034841 s and MPI exchange max is 0.0231794 s. Communication/waiting is much more prominent relative to compute than at the largest grid.
- MPI durations include peer waiting and host-staged MPI calls; they are not pure network latency/bandwidth. Different phase maxima may belong to different ranks and must not be summed into a wall-time breakdown. Separate diagnostic runs add synchronizations and cannot be treated as exact phase fractions of the uninstrumented runs.
- Neighbor Sendrecv calls proceed in a fixed top-then-bottom order, which can serialize exchanges along the rank chain. Scaling results therefore characterize this synchronous host-staged baseline; they do not establish an optimized communication limit.
- A single ignition and 500 steps produce a localized fire. Ranks without burned/burning cells still visit all their cells but can take different branches. Generalization to dense or multiple ignition patterns is untested.
- The jump from four to eight GPUs changes both GPU count and node count. These results alone do not isolate a network penalty: a controlled four-GPU comparison split across two nodes would be needed to separate placement from GPU count.

## Measurement limits

No SM utilization, achieved occupancy, power/energy time series or measured HBM bandwidth was collected in this sweep. Cell updates/second in the CSV is rows×columns×steps/runtime, not FLOP/s and not percentage of hardware peak. Earlier single-GPU measurements on 80 GB A100s should not be mixed into hardware-controlled ratios with this 40 GB study. Allocation/job metadata does not replace per-rank evidence; mappings in all eight-rank diagnostic logs verify actual use of both nodes.

## Completion and optional next experiment

The planned 1/2/4/8-GPU strong- and weak-scaling baseline is complete. Preserve this archive and analysis with the existing CPU, single-GPU and profiler results. Further runs should answer a specific question. The most direct follow-up is four GPUs on one node versus two GPUs per node across two nodes, keeping grid, steps, repetitions, code and GPU model fixed. This isolates a placement change more cleanly than comparing four and eight GPUs. No changes to the existing launcher are needed for the completed experiment.
