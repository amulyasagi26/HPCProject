# Wildfire: four-GPU placement comparison

Archive wildfire_gpu_placement_results.tar.gz; job 62947530; nid001141 and nid001177; A100-SXM4-40GB GPUs. Commit 921646cb63815817399a11468899b9d41be2ecfe. Four ranks/GPUs total, block 256, 500 steps, 5 repetitions per configuration. Placements: four GPUs on one node versus two GPUs on each of two nodes. Run folder placement-20261210T063335Z.

## Verification

Archive completion status is completed. Verified all 30 timed logs, their declared grid/rank/step values, positive finite runtimes, and all 6 separate diagnostics. Diagnostic mappings confirm the requested host/rank counts and distinct physical GPU UUIDs. All diagnostic final count totals match the expected 500-step central ignition: burning=2000, burned=499001, nonburnable=0. Count agreement is not a full spatial correctness proof, and these are separate diagnostic processes.

## Results

Values in seconds; sample SD uses denominator n−1. All five observations are retained.

| Grid | Placement | Mean | Sample SD | Median | Two-node mean change |
|---|---|---:|---:|---:|---:|
| 8192² | 1 node | 0.1281298 | 0.0314287 | 0.1142050 | — |
| 8192² | 2 node(s) | 0.1215648 | 0.0166796 | 0.1146930 | -5.124% |
| 16384² | 1 node | 0.3597492 | 0.0009705 | 0.3593130 | — |
| 16384² | 2 node(s) | 0.3606174 | 0.0004778 | 0.3604130 | +0.241% |
| 32768² | 1 node | 1.3444380 | 0.0005509 | 1.3443200 | — |
| 32768² | 2 node(s) | 1.3474360 | 0.0015434 | 1.3470200 | +0.223% |

## Interpretation and unresolved variability

- At 16384² the two-node mean is about 0.24% higher; at 32768² it is about 0.22% higher. The measured placement effect is small for this implementation and allocation. This is not proof of zero network cost or a universal result.
- At 8192², the first one-node run is 0.184345 s and the first two-node run is 0.151355 s. The remaining observations lie around 0.113–0.115 s. These slow first observations strongly affect both means and SDs; the apparent mean advantage of two nodes should not be presented as established.
- Median runtimes for 8192² are 0.114205 s (one node) and 0.114693 s (two nodes), a roughly +0.43% two-node change. Medians describe the same full dataset; no observations were deleted. The mechanism behind the first-run slowness is unmeasured. GPU clock state, initialization effects outside/inside timing, OS scheduling and resource contention are possibilities, not proven explanations.
- Repetition order alternated placement first/second by repetition in the supplied protocol. Only 5 repetitions per placement were collected. A separately labeled follow-up with logged warm-up processes and 10 measured repetitions per placement can check whether this small-grid result is stable. Preserve the original sample set.
- Diagnostics at 32768² show maximum MPI-exchange time 0.029923 s (one node) versus 0.0367206 s (two nodes); compute maxima also differ, 1.30686 versus 1.31329 s. These are separate instrumented observations. Maxima across phases can belong to different ranks; do not sum them or interpret the MPI difference as isolated network latency.
- Normal timed intervals exclude program startup, grid initialization and final host result retrieval. Diagnostics add synchronization. Node placement also changes physical GPUs, CPU processes and communication paths, so this is a controlled placement comparison rather than a pure network benchmark. SM utilization, power, energy and achieved HBM bandwidth were not recorded.

## Next step

Run only the targeted 8192² follow-up if resolving first-observation variability is important. Use the same binary and GPU model, keep both warm-up logs, collect 10 fresh processes per placement with alternating order, preserve rank mapping diagnostics, and label it a separate experiment. Larger-grid placement comparisons and 1/2/4/8 strong/weak scaling are already collected.
