# Serial, CPU OpenMP, and single-GPU CUDA wildfire simulation

A deterministic C++17 simulation for CSC 746, with a serial reference executable
and CPU OpenMP executable. An optional CUDA target supplies the single-GPU
version. CPU-only builds require a C++17 compiler, OpenMP, and CMake 3.16 or
newer; they do not require a CUDA toolkit.

The compact, versioned experiment record is indexed in
[`docs/EXPERIMENT_INDEX.md`](docs/EXPERIMENT_INDEX.md). Raw result archives,
build trees, and profiler databases are intentionally kept outside Git.

## Build and run

From the project directory:

```sh
cmake -S . -B build
cmake --build build
./build/wildfire 5 1 --show-grid
./build/wildfire_omp 5 1 --show-grid
./build/wildfire 5 1 --firebreak --show-grid
./build/wildfire 512 100
```

Both executables use the same command line:

`wildfire SIZE STEPS [--firebreak] [--show-grid] [--time] [--thread-info] [--cpu-time]`

- `SIZE` is a positive decimal integer; the grid has `SIZE * SIZE` cells.
- `STEPS` is a nonnegative decimal integer; zero prints the initialized state.
- `--firebreak` adds a full-height wall in column `SIZE / 2 + 1` and requires
  `SIZE >= 3`.
- `--show-grid` prints the final grid after the summary. Omit it for summary only.
- `--time` appends `elapsed_seconds=<seconds>` after the summary and any grid.
  It uses `std::chrono::steady_clock` to measure all requested updates and swaps,
  after both grids are initialized and before cell counting or output. Without
  this flag, successful output is unchanged.
- `--thread-info` is available only in `wildfire_omp` and requires at least one
  step. The first simulation update captures its actual OpenMP team size, every
  thread's OpenMP place, and the logical processors in that place. The captured
  values are printed after timing; no separate diagnostic team is created.
  With `OMP_PLACES=cores`, each valid place represents one physical core.
- `--cpu-time` enables the same wall timer as `--time` and also appends
  `process_cpu_seconds` and `average_logical_cpus` (process CPU time divided by
  wall time). Both clocks bracket the same update-and-swap loop. This is an
  optional utilization diagnostic, not a replacement for elapsed time.

The flags may appear in any order after the two numbers, once each. Repeated
flags, including `--time`, are argument errors. Numbers
must contain only decimal digits, fit in `std::size_t`, and have no sign or
whitespace. The cell count must fit in `std::size_t` and the vector's maximum
size. Available memory also limits the grid size; the simulation stores two
one-byte-per-cell grids. Invalid input or a reported allocation failure produces
an explanation on standard error and a nonzero exit status.

`wildfire` is the serial baseline. `wildfire_omp` uses an OpenMP parallel row
loop for each grid update. The implicit barrier completes the update before the
grids are swapped. Both targets are built from the same source and use the same
terrain, update rules, validation, output, and timed region. CMake links OpenMP
only to `wildfire_omp`.

## CUDA build and validation on Perlmutter

Run these commands in the project directory on a Perlmutter GPU node. Replace
`<project>` with the NERSC project account to charge:

```sh
module load cudatoolkit
salloc --nodes 1 --constraint gpu --qos shared_interactive --time 00:30:00 \
    --account <project> --gpus 1
srun --nodes 1 --ntasks 1 --gpus 1 --cpu-bind=cores --pty bash
# Run the remaining commands inside the compute-node shell opened by srun.
cmake -S . -B build-cuda -DCMAKE_BUILD_TYPE=Release \
    -DWILDFIRE_ENABLE_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=80
cmake --build build-cuda --target wildfire wildfire_cuda --verbose
./scripts/validate_cuda.sh build-cuda
./build-cuda/wildfire_cuda 512 100 --time
```

`wildfire_cuda` accepts
`SIZE STEPS [--firebreak] [--show-grid] [--time] [--block-size 128|256|512]`.
It supports 128x1x1, 256x1x1, and 512x1x1 blocks and uses 256x1x1 by default.
The option is decimal, appears at most once, and is rejected unless 128, 256,
or 512 is requested. One CUDA thread processes one cell; excess threads return
after a bounds check. The implementation also rejects block sizes above the
selected device's maximum threads per block and grid sizes above its maximum
grid dimension. It prints the actual `cuda_block_dimensions` and
`cuda_grid_dimensions` with `--time`. Two device grids are allocated once. The initialized host grid is
uploaded once, every update kernel reads only the current device grid and
writes the next one, device pointers swap after each step, and the final grid is
downloaded once. CUDA allocations, transfers, launches, synchronized execution,
and releases are checked for errors.

With `--time`, the program reports the assigned GPU model, CUDA block and grid
dimensions, and these host-clock intervals in seconds:

- `upload_seconds`: the initial host-to-device copy plus an error-checked
  `cudaDeviceSynchronize` that confirms the upload completed before update-loop
  timing begins.
- `update_loop_seconds`: all kernel launches and swaps, ending only after
  `cudaDeviceSynchronize` confirms that the final update completed.
- `download_seconds`: the synchronous final device-to-host copy.
- `host_input_to_host_result_seconds`: the enclosing interval from the initial
  grid being ready in host memory through the final grid being back in host
  memory. It includes the upload completion wait and the preceding three
  intervals but excludes device allocation, initialization, result counting,
  and printing.

`elapsed_seconds` repeats `update_loop_seconds` under the serial program's field
name so CPU and GPU update-loop results can be consumed consistently.

The validation script compares complete output grids, not only state totals,
against `wildfire` for every supported block size: zero steps, open terrain,
a firebreak, and a 129x129 grid. The 129x129 case includes the partial final
block with all 16,641 cells:

```sh
for block_size in 128 256 512; do
  diff <(./build-cuda/wildfire 5 0 --show-grid) \
       <(./build-cuda/wildfire_cuda 5 0 --show-grid --block-size "${block_size}")
  diff <(./build-cuda/wildfire 5 6 --show-grid) \
       <(./build-cuda/wildfire_cuda 5 6 --show-grid --block-size "${block_size}")
  diff <(./build-cuda/wildfire 5 6 --firebreak --show-grid) \
       <(./build-cuda/wildfire_cuda 5 6 --firebreak --show-grid --block-size "${block_size}")
  diff <(./build-cuda/wildfire 129 100 --show-grid) \
       <(./build-cuda/wildfire_cuda 129 100 --show-grid --block-size "${block_size}")
done
```

The 129x129 case exercises a partial final CUDA block. Do not add `--time` to
correctness comparisons because timing and device metadata are intentionally
additional output. CUDA is disabled by default, so the CPU build and
`scripts/benchmark_cpu.sh` workflow below are unchanged.

### Controlled CUDA measurements

Build a CUDA Release executable on a GPU node, then run the full experiment:

```sh
./scripts/benchmark_gpu.sh build-cuda
./scripts/benchmark_gpu.sh --quick build-cuda
```

Full mode tests grid sides 512, 1024, 2048, 4096, 8192, and 16384 with block
sizes 128, 256, and 512, 100 steps, and five repetitions: 90 timed runs.
Quick mode uses 129 and 512, all three block sizes, and two repetitions.
Each invocation creates a new timestamped directory under `results/` and saves
exact commands, raw outputs, the Git revision/status, CMake cache, compiler and
build metadata, GPU identity, Slurm allocation, original arguments, and
completion status. The script requires both executables and successful complete-grid
CUDA correctness validation before any timing run. Missing executables,
validation failures, malformed timing values, incorrect reported block dimensions,
and incomplete repetition sets mark the result failed while preserving raw logs.
`timings.csv` contains every run; `averages.csv` contains arithmetic mean and
sample standard deviation (denominator repetitions minus one) for upload,
update-loop, download, host-input-to-host-result, and elapsed times.

## Optional MPI + CUDA target

`wildfire_mpi_cuda` is built only with `WILDFIRE_ENABLE_CUDA=ON` and
`WILDFIRE_ENABLE_MPI_CUDA=ON`. The following is the validated Perlmutter build.
It uses GNU `g++-14` for ordinary C++ and as nvcc's host compiler, while the
Cray `CC` wrapper supplies MPI C++. `MPI_ASSUME_NO_BUILTIN_MPI=ON` prevents
CMake's compiler checks from assuming that the non-wrapper GNU compiler has
built-in MPI support:

```sh
module load PrgEnv-gnu cudatoolkit cray-mpich
cmake -S . -B build-mpi-cuda -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_CXX_COMPILER=/usr/bin/g++-14 \
  -DCMAKE_CUDA_HOST_COMPILER=/usr/bin/g++-14 \
  -DMPI_CXX_COMPILER=CC \
  -DMPI_ASSUME_NO_BUILTIN_MPI=ON \
  -DWILDFIRE_ENABLE_CUDA=ON \
  -DWILDFIRE_ENABLE_MPI_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=80
cmake --build build-mpi-cuda --target wildfire wildfire_cuda wildfire_mpi_cuda --verbose
```

This split compiler configuration is the successful recorded build. An earlier
wrapper-only attempt was unsuccessful because nvcc did not receive the MPI
headers. That failed attempt is build-history context, not a validated
alternative to the command above.

The executable interface is `ROWS COLUMNS STEPS [--firebreak] [--show-grid]
[--time] [--block-size 128|256|512] [--diagnostic]`. It decomposes horizontal
rows evenly (earlier ranks receive an extra row), with one rank per GPU. The
mapping uses `SLURM_LOCALID` when available and otherwise a hostname-local
fallback. If a task exposes only CUDA device 0, the executable maps that task to
visible device 0 rather than incorrectly rejecting Slurm-local GPU IDs such as
1--3. The GPU UUID comes from `cudaDeviceProp.uuid` after `cudaSetDevice`.
Output records hostname, rank, Slurm local ID, visible CUDA index, GPU UUID,
local rows, and global row offset.

Every rank keeps two device grids with top/bottom halo rows. Each step copies
only the first and last local device rows to reusable host buffers, exchanges
those boundary rows with `MPI_Sendrecv`, uploads received halos, launches a
CUDA kernel over local rows, and swaps device grids. This is a synchronous
communication baseline; computation and halo exchange are not overlapped. A
normal run relies on the blocking halo copies for the required dependencies and
performs one final device synchronization before stopping the distributed
update-loop timer. It does not add per-phase clocks or per-kernel diagnostic
synchronizations.

With `--time`, all ranks perform one start barrier, then the root prints the
maximum synchronized update-loop wall time. `--diagnostic` adds deliberately
synchronized measurements for boundary staging, MPI-only exchange, halo
uploads, kernel execution, and final result transfer, plus rank mappings, final
per-rank counts, and communication bytes. The reported initialization scope is
the per-rank host grid-with-halos construction and two initial full device-grid
uploads; allocation, terrain construction, and MPI/CUDA startup are outside it.
Initialization and final download are outside the distributed update loop.
Before simulation, ranks exchange hostnames and GPU UUIDs and abort if two ranks
on the same node selected the same physical GPU. Complete local grids are
gathered to rank zero only when `--show-grid` is requested.

Perlmutter 1/2/4-GPU launch examples:

```sh
salloc --nodes 1 --constraint gpu --gpus-per-node 4 --time 00:30:00 --account <project>
srun --nodes 1 --ntasks 1 --gpus 1 --cpu-bind=cores \
  ./build-mpi-cuda/wildfire_mpi_cuda 129 129 6 --show-grid
srun --nodes 1 --ntasks 2 --gpus-per-task 1 --cpu-bind=cores \
  ./build-mpi-cuda/wildfire_mpi_cuda 129 129 6 --show-grid
srun --nodes 1 --ntasks 4 --gpus-per-task 1 --cpu-bind=cores \
  ./build-mpi-cuda/wildfire_mpi_cuda 129 129 6 --show-grid
```

For 8 ranks on two nodes, use:

```sh
salloc --nodes 2 --ntasks-per-node 4 --constraint gpu --gpus-per-node 4 --time 01:00:00 --account <project>
srun --nodes 2 --ntasks 8 --gpus-per-task 1 --cpu-bind=cores \
  ./build-mpi-cuda/wildfire_mpi_cuda 4096 16384 500 --time
```

From a one-node, four-GPU allocation, run the validated single-GPU and default
1/2/4-rank correctness checks, then either the quick smoke benchmark or full
benchmark:

```sh
srun --nodes 1 --ntasks 1 --gpus-per-task 1 --cpu-bind=cores \
  ./scripts/validate_cuda.sh build-mpi-cuda
./scripts/validate_mpi_cuda.sh --ranks 1,2,4 build-mpi-cuda
./scripts/benchmark_mpi_cuda.sh --quick build-mpi-cuda
./scripts/benchmark_mpi_cuda.sh --ranks 1,2,4 build-mpi-cuda
```

Eight-rank validation and benchmarking require a two-node allocation with four
tasks and four GPUs per node:

```sh
salloc --nodes 2 --ntasks-per-node 4 --constraint gpu --gpus-per-node 4 \
  --time 01:00:00 --account <project>
./scripts/validate_mpi_cuda.sh --ranks 8 build-mpi-cuda
./scripts/benchmark_mpi_cuda.sh --ranks 1,2,4,8 build-mpi-cuda
```

Validation defaults to ranks 1, 2, and 4; rank 8 is opt-in and uses two nodes
with four tasks per node under Slurm. It extracts exactly the requested number
of grid rows at the requested width, excludes metadata and timing lines, and
then compares complete grid content. The benchmark passes its requested rank
list to validation, launches the single-GPU baseline through the same launcher
helper, keeps normal repetitions free of `--diagnostic`, and stores one separate
diagnostic phase run per configuration in `diagnostics.csv`.

Full strong scaling covers 8192², 16384², and 32768²; weak scaling covers 4096
local rows × 16384 columns per GPU. The default rank list is 1/2/4 GPUs and an
explicit rank list may add 8 GPUs. Both use 500 steps and five repetitions.
Quick mode is for local/MPI smoke checks only. MPI, CUDA, and GPU performance
validation require execution on Perlmutter and cannot be claimed from
shell/mock checks.

### Recorded Perlmutter evidence and local limits

The [experiment index](docs/EXPERIMENT_INDEX.md) links the archived analyses for
runtime checks completed previously on Perlmutter. They include the 80 GB A100
single-GPU sweep and profiles, the 40 GB A100 1/2/4- and 1/2/4/8-GPU MPI+CUDA
correctness/scaling runs, and the four-GPU placement study. These are recorded
experiment results, not tests rerun while integrating the documentation.

A local Mac CPU build can check CPU behavior and documentation/script hygiene,
but it cannot execute CUDA kernels, GPU profiling, Cray MPI, Slurm GPU mapping,
or the Perlmutter multi-GPU launch commands. Those local limitations do not
invalidate the linked Perlmutter records, and local checks must not be described
as fresh CUDA/MPI runtime validation.

## CPU performance measurements on Perlmutter

Build an optimized executable with the compiler environment you intend to use:

```sh
cmake -S . -B build-release -DCMAKE_BUILD_TYPE=Release
cmake --build build-release --verbose
```

Run measurements inside a Perlmutter CPU compute-node allocation obtained using
your project's allocation and scheduling instructions. Use the same compiler,
build, and node configuration for every run. For example, after replacing
`<project>` with the appropriate NERSC project:

```sh
salloc --nodes 1 --constraint cpu --qos interactive --time 00:30:00 --account <project>
srun --nodes 1 --ntasks 1 --cpus-per-task 128 --cpu-bind=cores \
    ./scripts/benchmark_cpu.sh
```

The script configures and rebuilds both Release executables, then runs 100 steps
five times for sizes 512, 1024, 2048, and 4096. It measures the serial executable
and `wildfire_omp` with 1, 2, 4, 8, 16, 32, and 64 threads. OpenMP runs use
static row scheduling, bind threads to cores, and disable dynamic team sizing.
Because Slurm counts both hardware threads on each Perlmutter CPU core, the
script checks that the Slurm step supplies at least 128 logical CPUs per task
for the 64-thread, one-thread-per-physical-core case. Hardware failures name
`hardware-check.log`; build failures name `build.log` and print its final lines.
Run the script itself through `srun` so its hostname and CPU details describe
the compute node rather than a login node. Do not add `--show-grid` to
performance runs.

Before timing, the script compares complete serial and 64-thread OpenMP grids
for a 5 by 5 open-grid case, a 5 by 5 firebreak case, and a 129 by 129 open-grid
case after 100 steps. These checks do not use `--time`. Their full outputs and
diffs are retained under `correctness/`; the 129 by 129 comparison includes all
16,641 cells, not just state totals.

The script also runs one untimed, one-update placement probe at each requested thread count
with the same `OMP_DYNAMIC=false`, `OMP_PROC_BIND=close`, and `OMP_PLACES=cores`
settings used for measurements. `thread-teams.csv` records the requested and
actual team sizes and number of distinct core places. `thread-placement.csv`
maps every OpenMP thread to its core place and logical processor IDs; the
per-CPU table in `node.txt` maps those IDs to physical core and socket IDs.
Per-probe raw output is retained in `thread-placement-threads*.txt`. The script
stops before timing if the runtime creates a different team size than requested;
under Slurm, it also requires one distinct core place per OpenMP thread. The
one-thread probe selects a physical-core processor set. Every serial timing is
bound to that same set with `taskset`, and `serial-placement.txt` records and
verifies the affinity. Each timed one-thread OpenMP run must report the same
core. This binding is mandatory under Slurm. Hosts such as macOS without a
supported affinity interface record `unavailable` and may run quick mode, but
cannot validate the production placement requirement.

Each invocation creates a new directory under `results/`, named with its UTC
timestamp, node, Slurm job ID, and process ID. It refuses to reuse an existing
directory (with a `full` or `quick` suffix). All 160 full-mode timed program invocations have separate output files, and
`raw-results.txt` contains the same labeled outputs and exact commands in one
file. Each timed OpenMP process prints the team/core map captured by its first
timed update only after elapsed time has been captured.
`timings.csv` retains every elapsed time in tabular form, together with the
requested and observed team sizes. `averages.csv` reports the arithmetic mean
and sample standard deviation (denominator `repetitions - 1`) for every
executable, size, and thread-count configuration, plus speedup computed against
the serial average for the same grid size. The directory also contains the
verbose Release build log, `CMakeCache.txt`, compiler version, loaded modules,
Git revision and status, Slurm environment, threading settings, and node/CPU
details. The optional first and second script arguments select a build directory
and results parent directory, respectively.

For a complete local workflow check, use quick mode. It retains both raw repeats,
computes sample standard deviation, checks the full 129 by 129 grids, benchmarks
32 and 129 grids for 10 steps, and sweeps 1, 2, and 4 threads:

```sh
./scripts/benchmark_cpu.sh --quick
./scripts/benchmark_cpu.sh --quick --cpu-time
```

`--cpu-time` is also accepted in full mode. It adds process CPU seconds and the
average-logical-CPU ratio to every raw run and `timings.csv`; without it those
columns contain `not_requested`. Quick mode requires four online logical CPUs,
while full mode preserves the 128-logical-CPU preflight requirement.

Keep the complete new results directory. The reported times cover the update
loop and grid swaps only, not initialization, counting, output, or total job
runtime.

## States and rules

| Symbol | State |
| --- | --- |
| `.` | Vegetation |
| `F` | Burning |
| `x` | Burned |
| `#` | Non-burnable firebreak |

Rows and columns start at zero, with row zero at the top. Initially all cells are
vegetation except the burning cell at `(SIZE / 2, SIZE / 2)` and the optional
wall. Division is integer division, so a 4 by 4 grid starts burning at `(2, 2)`.

Each step turns burning cells into burned cells. Vegetation catches fire if a
north, south, west, or east neighbor is burning in the current grid. Diagonals do
not participate and edges do not wrap. Burned cells and firebreaks stay unchanged.
The program reads `current`, assigns every cell in `next`, then swaps the grids.
It completes exactly the requested number of steps, even after the fire dies out.
Counting and printing happen only after the final step.

For `./build/wildfire 5 1 --show-grid`, the output is:

```text
size=5 steps=1 vegetation=20 burning=4 burned=1 nonburnable=0
.....
..F..
.FxF.
..F..
.....
```

## Where to make changes

In `wildfire.cpp`, edit `make_initial_grid(size, firebreak)` to move the ignition
point or change the terrain. Edit `advance_one_step(current, next, size)` to
change the spread rules. `main` validates the arguments, allocates the two grids,
runs the step loop, swaps the grids, and calls `print_result`.

## Acceptance checks

Useful checks after building are:

```sh
./build/wildfire 5 0 --show-grid
./build/wildfire 5 1 --show-grid
./build/wildfire 5 2 --show-grid
./build/wildfire 5 6 --firebreak --show-grid
./build/wildfire 1 0 --show-grid
./build/wildfire 1 1 --show-grid
./build/wildfire 1 2 --show-grid
./build/wildfire 4 0 --show-grid
./build/wildfire 5 2
```

The 5 by 5 open grid at step 2 must have 12 vegetation, 8 burning, and 5 burned
cells. The firebreak run at step 6 must print five `xxx#.` rows, with 5 vegetation,
0 burning, 15 burned, and 5 non-burnable cells. The 1 by 1 grid is `F` at step 0
and `x` at steps 1 and 2.

These commands must fail with an explanation:

```sh
./build/wildfire 0 2
./build/wildfire 5 -1
./build/wildfire 2 1 --firebreak
./build/wildfire 5 2 --unknown
./build/wildfire 5 2 --time --time
```

Compare complete serial and OpenMP output without `--time` for small cases:

```sh
for arguments in \
    "1 0 --show-grid" \
    "1 2 --show-grid" \
    "4 3 --show-grid" \
    "5 2 --show-grid" \
    "5 6 --firebreak --show-grid"; do
    diff <(./build-release/wildfire $arguments) \
         <(OMP_NUM_THREADS=4 ./build-release/wildfire_omp $arguments)
done
```

For larger cases, compare summaries at several thread counts:

```sh
./build-release/wildfire 512 100 > /tmp/wildfire-serial.txt
for threads in 1 2 4 8 16 32 64; do
    OMP_NUM_THREADS=$threads ./build-release/wildfire_omp 512 100 \
        > /tmp/wildfire-omp.txt
    diff /tmp/wildfire-serial.txt /tmp/wildfire-omp.txt
done
```
