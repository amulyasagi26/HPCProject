# Wildfire MPI + CUDA: 1/2/4-GPU baseline

Source archive: wildfire_mpi_cuda_results.tar.gz. Commit 921646cb63815817399a11468899b9d41be2ecfe. Job 62945966, nid001328, four A100-SXM4-40GB GPUs. Full run: 2026-12-10 05:49:06–05:57:06 UTC; 500 steps, five repetitions. Explicit GNU C++ / Cray MPI wrapper discovery resolved missing mpi.h during the original build.

## Validation

Verified 60 distributed timing rows, 12 configuration summaries, 15 single-GPU comparisons, 12 separate diagnostic runs and 27 passing small-grid correctness cases. Recomputed every distributed mean and sample standard deviation and matched the reported values. Quick mode also completed with 24 timings. Small-grid validation covers square/rectangular/firebreak cases and 0/1/6 steps; it does not prove every large final grid cell is correct.

## Strong scaling

Runtime is maximum-rank synchronized update-loop wall time, excluding initialization and final result retrieval. Speedup = one-rank MPI+CUDA mean / p-rank mean; efficiency = speedup / p. These use the MPI implementation baseline, not the separate single-GPU executable.

| Grid | GPUs | Mean seconds | Sample SD seconds | Speedup | Efficiency |
|---|---:|---:|---:|---:|---:|
| 8192² | 1 | 0.3227344 | 0.000032254 | 1.0000× | 100.00% |
| 8192² | 2 | 0.1766938 | 0.000849515 | 1.8265× | 91.33% |
| 8192² | 4 | 0.1135606 | 0.000641453 | 2.8420× | 71.05% |
| 16384² | 1 | 1.2951580 | 0.000156109 | 1.0000× | 100.00% |
| 16384² | 2 | 0.6651898 | 0.000533035 | 1.9471× | 97.35% |
| 16384² | 4 | 0.3609036 | 0.001438346 | 3.5887× | 89.72% |
| 32768² | 1 | 5.2055120 | 0.000105451 | 1.0000× | 100.00% |
| 32768² | 2 | 2.6223460 | 0.000516362 | 1.9851× | 99.25% |
| 32768² | 4 | 1.3442120 | 0.000342958 | 3.8725× | 96.81% |

## Weak scaling

Each GPU owns 4096 rows × 16384 columns; global rows grow with GPU count. Efficiency = one-GPU weak runtime / p-GPU weak runtime.

| GPUs | Global rows × columns | Mean seconds | Efficiency |
|---|---|---:|---:|
| 1 | 4096 × 16384 | 0.3252822 | 100.00% |
| 2 | 8192 × 16384 | 0.3413576 | 95.29% |
| 4 | 16384 × 16384 | 0.3610138 | 90.10% |

## Diagnostic evidence and limits

- For 32768², the separate four-rank diagnostic reports max compute 1.30663 s, max MPI exchange 0.029893 s, max halo download staging 0.0115285 s and max halo upload 0.00984642 s. These maxima can come from different ranks; do not sum them into a wall-time breakdown. Diagnostics contain extra synchronizations and are separate from the five-repeat performance measurements.
- Diagnostic rank-to-GPU UUIDs are distinct on nid001328. CUDA ordinal 0 per process is consistent with one GPU visible per task; it does not indicate all ranks used the same physical GPU.
- Fire remains spatially localized. At 32768²/four ranks/500 steps, ranks 0 and 3 contain no burning or burned cells, yet each still processes its full assigned rows. This branch/workload distribution limits generalization to different ignition patterns.
- Halo exchange uses host staging and ordered neighbor MPI_Sendrecv calls. MPI time includes waiting for peers and cannot be interpreted as pure network transfer time. Larger grids improve measured scaling as local computation grows relative to communication overhead; the data support this trend without identifying a unique hardware bottleneck.
- Current GPUs are 40 GB A100 models; earlier standalone GPU studies used 80 GB A100 models. Do not combine those earlier measurements into hardware-controlled speedup ratios. The 15 same-allocation standalone comparisons are the appropriate reference.
- Use the same 40 GB GPU class for the next two-node study if available. Rerun 1/2/4 controls alongside 8 ranks within the new allocation. Raw elapsed update time does not measure GPU power, achieved bandwidth or SM utilization.

## Next experiment

Two nodes with four GPUs each. Run quick validation and then full --ranks 1,2,4,8, preserving one-/two-/four-GPU controls on the new allocation. Expected full distributed observations: 80; standalone comparisons: 15; diagnostic configurations: 16. Verify two hostnames, four distinct GPU UUIDs per node, and eight global ranks before interpreting results.
