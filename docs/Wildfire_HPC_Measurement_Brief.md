# Wildfire HPC Measurement Brief

**CSC 746 · Project requirements and experiment plan**

## What the project needs to explain

Use the same wildfire workload to study how a CPU and a GPU behave as work and parallelism change. For every major speedup, slowdown, peak, or idle period, record what ran, where it ran, when it happened, and which measurement supports the explanation. If the cause remains uncertain, name the competing explanations and the measurement that would distinguish them.

## Implementations and comparisons

The current repository at `d19eba6` has serial C++ and CPU OpenMP. The written proposal covers those CPU experiments. The single GPU CUDA version is the planned extension. If the study includes OpenMP target offload as another GPU implementation, measure and label it separately on the same GPU.

| Experiment | Change | Controls and evidence |
| --- | --- | --- |
| Serial CPU workload size | Grid side `L` = 512, 1024, 2048, 4096 | Keep the ignition, rules, and 100 steps fixed. Report elapsed time and cell updates per second. |
| CPU thread scaling | OpenMP threads = 1, 2, 4, 8, 16, 32, 64 at each `L` | Use one CPU node and the same Release build. Log the actual team size and core placement. Identify where adding threads stops producing a clear improvement. |
| CUDA workload size | Same four values of `L` on one GPU | Use one CUDA thread per cell and two device grids. Copy the initial grid to the GPU once, run all steps on the GPU, and copy the final grid back once. Record the CUDA block size and hold it fixed across the size sweep. |
| CPU versus GPU | Compare serial, OpenMP, and CUDA at each `L` | Compare the same timing window. Show where CUDA first beats the fastest measured CPU configuration if a crossover appears. Record node types so differences between platforms are visible. |

Before collecting performance data, compare complete final grids against serial for open terrain and a firebreak. Keep the hand checked 5×5 cases and add a grid such as 129×129. It has enough rows for 64 OpenMP workers and exercises the CUDA boundary check for a typical block size. Check both zero steps and several updates before trusting a new GPU implementation.

## Timing windows and statistics

| Window | What to measure |
| --- | --- |
| Grid updates | Start with the two grids ready. Time every step and swap. For CUDA, wait for the last update to finish before stopping the host clock. The current CPU `--time` measures this window. |
| Host input to host result | With buffers prepared, start from the initial grid in host memory and stop when the final grid is in host memory. Include the upload and download in this CUDA time. Keep counting and printing outside the window. Record startup and allocation separately if they are part of an observed delay. |
| GPU trace | Record timestamps for CPU launches, GPU kernels, transfers, and gaps. Mark initialization, upload, step loop, download, and completion. Use the trace to see which phases overlap or leave the device waiting. |

Use five unprofiled runs per configuration. Keep the individual values and report the mean and sample standard deviation in seconds. Repeat representative cases with profiling enabled for diagnosis. Save the exact command, revision, build flags, job ID, node, CPU model, threading and binding settings, and the GPU model and memory size actually assigned. On Perlmutter, Slurm counts logical CPUs. Check actual physical core placement before labeling the 64 thread result as a 64 core run.

- **Speedup versus serial** = serial mean time ÷ tested mean time at the same `L` and with the same timing window.
- **OpenMP scaling** = OpenMP one thread mean ÷ OpenMP `P` thread mean. Divide that ratio by `P` for parallel efficiency. Label the baseline on each plot.
- **Cell throughput** = `L × L × steps` ÷ mean elapsed seconds. Each update processes one cell for one step. This metric describes useful work for the project.

## How to explain peaks and idle time

| What to capture | What to look for |
| --- | --- |
| CPU activity | Record process CPU time and elapsed time for the same window. Their ratio gives the average number of logical CPUs occupied, including time spent actively waiting. A CPU activity trace or per thread sampling, where available, shows when individual workers become busy or stop. Compare this with the work distribution and step barriers. |
| GPU activity | Capture an Nsight Systems CUDA trace for a representative small run and large run on the assigned GPU. Label periods of kernels, copies, and gaps on the same time axis as the host calls. Report the fraction of the update window covered by at least one kernel. For longer diagnostic runs, sample `nvidia-smi` GPU utilization and memory used in MiB, with device ID, timestamps, and sampling interval. Use the trace for short gaps that samples can miss. |
| Peaks and sustained activity | Report the highest observed sample with its time, metric, units, and phase. Also report typical activity during the main update loop. GPU memory allocated, time spent accessing GPU memory, and measured bandwidth describe different quantities. Use a published hardware ceiling only for the same device or socket scope and the same metric. |

For a CPU plateau, check whether the change in time is bigger than the variation across runs. Look at worker activity and binding. Treat limited bandwidth as a hypothesis until a matching bandwidth measurement supports it. For a GPU gap, use the trace to see whether it coincides with host setup, a transfer, or a gap between kernel launches. An interval can have zero kernel activity while a copy is in progress. Report the interval and its duration before attributing a cause. Mark metrics the tools cannot collect as unavailable.

**Per observation, record** the run ID, time or thread range, measured value and units, phase, likely cause, evidence for it, and any unresolved alternative. This gives each claim in the report a trace or a set of raw runs the reader can check.

## Workload check from the current code

I checked the serial state counts locally for the four open grids at 100 steps. These are correctness and workload counts.

| Grid side `L` | Cell updates | Still vegetation at step 100 |
| ---: | ---: | ---: |
| 512 | 26,214,400 | 92.29% |
| 1,024 | 104,857,600 | 98.07% |
| 2,048 | 419,430,400 | 99.52% |
| 4,096 | 1,677,721,600 | 99.88% |

Each grid ends with 400 burning cells and 19,801 burned cells. The largest grid performs 64 times as many updates as the smallest, and a greater share of its cells stays in the vegetation branch. This matters when interpreting a change in time per cell as the grid grows.

## Results to show

1. **CPU scaling.** Plot mean time and variation versus thread count, with a line for each grid size. Plot speedup versus serial with the baseline stated. Discuss where doubling threads helps and where the gain falls within run variation.
2. **CPU and GPU comparison.** Plot time from host input to host result versus grid size for serial, OpenMP, and CUDA. Show the CUDA update and transfer times alongside it to explain where the total comes from.
3. **Activity timeline.** Annotate a representative CUDA trace with timestamps for the main work, peaks, transfers, and gaps. Pair it with CPU activity for a few thread counts around any scaling plateau. Keep the raw runs, profiler files, and notes linked to the figures.

The first data checkpoint is the existing CPU sweep on a Perlmutter compute node with verified core placement. Follow it with the CUDA correctness check, timing sweep, and focused traces. Perlmutter timings and GPU traces are pending.

## Tool references

- [NERSC Perlmutter architecture](https://docs.nersc.gov/systems/perlmutter/architecture/)
- [NERSC CPU and GPU affinity](https://docs.nersc.gov/jobs/affinity/)
- [NERSC Nsight Systems on Perlmutter](https://docs.nersc.gov/performance/readiness/#nsight-systems)
- [NVIDIA CUDA timing guidance](https://docs.nvidia.com/cuda/cuda-c-best-practices-guide/#timing)
- [NVIDIA GPU utilization sampling](https://docs.nvidia.com/deploy/nvidia-smi/index.html#utilization)
