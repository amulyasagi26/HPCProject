# Wildfire placement repeat: final conclusion

Source: wildfire_placement_repeat.tar.gz, folder placement-repeat-20261210T073310Z. Four GPUs total, grid 8192², 500 steps, ten fresh-process timed repetitions per placement, following separately logged warm-up processes. The archive has no completion marker and lacks both planned diagnostic logs; it is a complete timing subset, not a fully completed original protocol.

All 20 timed output files contain a unique positive finite distributed update-loop time and declare mpi_ranks=4, rows=8192, columns=8192, steps=500. One log includes the informational line “srun: Step created for StepId=62948727.17”; the expected timing fields remain intact. No cause for missing diagnostics is established by these files.

| Placement | n | Mean (ms) | Sample SD (ms) | Median (ms) |
|---|---:|---:|---:|---:|
| Four GPUs on one node | 10 | 113.9924 | 0.81846 | 114.041 |
| Two GPUs per node, two nodes | 10 | 113.5791 | 0.78312 | 113.591 |

The two-node mean is approximately 0.36% lower. This difference is small relative to the observed run-to-run spread; do not claim a material two-node speed benefit. This follow-up contains no similarly slow initial measurements to those in the original five-repetition placement study. The original slow measurements must remain in their original dataset. Warm-up and the new allocation/protocol may affect results; their individual effects are not isolated.

The previous placement archive already contains six diagnostic runs with verified rank-to-GPU/node mappings and final cell counts. Those diagnostics provide context, but cannot establish the unlogged mappings or phase behavior of this follow-up. Normal runtime code checks distinct UUIDs per node before timing, but normal logs do not record every mapping.

The targeted follow-up supports stable update-loop runtimes near 114 ms for both placements. Preserve it separately from the original placement results. No additional repeat is required to document the observed placement result honestly; missing follow-up diagnostics should be disclosed.

Remaining work outside report/slides: document the successful explicit-GNU/Cray-MPI CMake configuration, consolidate compact analysis tables/figures and experiment provenance in the repository, review staged files, commit intended documentation, and release unused Slurm allocations. The planned CPU/OpenMP, single-GPU CUDA, 1/2/4/8-GPU MPI scaling and placement timing experiments are collected. Hardware utilization counters, energy/power traces and hardware-peak efficiency were not measured and must not be claimed.
