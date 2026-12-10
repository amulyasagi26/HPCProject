# Wildfire GPU block-size and workload sweep

## Provenance and validation

started_at_utc=2026-12-10T04:24:04Z
source_directory=/pscratch/sd/a/amulya/TermProject/HPCProject
build_directory=/pscratch/sd/a/amulya/TermProject/HPCProject/build-cuda-gnu
mode=full
grids=512 1024 2048 4096 8192 16384
block_sizes=128 256 512
steps=100
repetitions=5
invocation=scripts/benchmark_gpu.sh /pscratch/sd/a/amulya/TermProject/HPCProject/build-cuda-gnu

GPU: 0, NVIDIA A100-SXM4-80GB, 81920 MiB, 8.0

Source revision and working tree status:
```
1ee5cce7e01611616916b0776855260ed42d34a8
?? build-cuda-gnu/
?? build-perlmutter-gnu/
?? grid4096_threads64.sqlite
?? grid512_threads16.sqlite
?? grid512_threads64.sqlite
```

completion_status=completed
completed_at_utc=2026-12-10T04:25:25Z
timed_runs=90

Archive verified: 90 raw CSV observations; 18 configurations with 5 repetitions each; 14 full-grid correctness tests passed. All five timing means and sample standard deviations were recomputed from timings.csv and matched averages.csv. Correctness cases cover zero steps, open terrain, firebreaks and a 129×129 boundary case; full-grid comparisons were not performed for every large benchmark grid.

## Measured update time

All values below are milliseconds for 100 steps, mean ± sample standard deviation (n=5).

| Grid | Block 128 | Block 256 | Block 512 |
|---|---:|---:|---:|
| 512² | 0.639599 ± 0.008463 | 0.616436 ± 0.006936 | 0.596169 ± 0.009358 |
| 1024² | 1.191472 ± 0.005694 | 1.152132 ± 0.003028 | 1.151226 ± 0.005276 |
| 2048² | 3.362842 ± 0.002811 | 3.302954 ± 0.009061 | 3.338834 ± 0.004484 |
| 4096² | 16.721560 ± 0.011395 | 15.825280 ± 0.008160 | 15.497580 ± 0.007603 |
| 8192² | 65.462100 ± 0.022644 | 61.879520 ± 0.016486 | 60.440320 ± 0.008696 |
| 16384² | 262.527000 ± 0.023495 | 248.450600 ± 0.029390 | 243.451000 ± 0.035986 |

## Findings and limits

- Block 512 has the lowest update mean at five of six grid sizes; block 256 wins at 2048². At 1024² the 256/512 difference is only 0.906 microseconds and is smaller than the individual sample standard deviations; no meaningful separation is established.
- At block 512, update runtime grows 3.900× from 4096² to 8192² and 4.028× from 8192² to 16384², compared with a 4× increase in cells at each step. This is workload scaling on one GPU, not scaling across GPUs.
- At 16384²/block 512, update mean is 243.451 ms and upload-through-download mean is 283.716 ms. Upload plus download contributes 40.26482 ms, or 14.19% of that interval. This interval does not include all fresh-process startup and allocation costs.
- At 16384², block 512 reduces update time by 7.27% relative to block 128 and 2.01% relative to block 256. These are observed configuration differences, not an established hardware explanation.
- Download variability is larger at 16384² with blocks 128 and 256 (sample SD about 3 ms) than with 512 (0.178 ms). Raw repetitions and later traces should be examined before attributing the cause.
- Configurations ran in fixed order. Clock changes, thermal state and other time-dependent conditions are possible confounders; close rankings should not be generalized from this sweep alone.
- Timing alone does not measure SM utilization, occupancy, achieved memory bandwidth, peak power, or reasons for gaps. Pending CUDA timelines can show kernel/copy activity and CUDA API intervals; gaps do not establish that the entire shared GPU was idle.
- Prior CPU measurements only extend through 4096². No CPU/GPU speedup is claimed here for 8192² or 16384².

## Next evidence

Collect six separate Nsight Systems traces: (512,128), (512,512), (2048,256), (2048,512), (16384,128), (16384,512), each for 100 steps. Preserve application output, profiler logs, SQLite exports, GPU identity and allocation metadata. Use original unprofiled runs for performance comparisons; traces may perturb runtime.
