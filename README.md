# Serial and CPU OpenMP wildfire simulation

A deterministic C++17 simulation for CSC 746, with a serial reference executable
and a CPU OpenMP executable. Build it with a C++17 compiler, OpenMP, and CMake
3.16 or newer.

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

`wildfire SIZE STEPS [--firebreak] [--show-grid] [--time] [--thread-info]`

- `SIZE` is a positive decimal integer; the grid has `SIZE * SIZE` cells.
- `STEPS` is a nonnegative decimal integer; zero prints the initialized state.
- `--firebreak` adds a full-height wall in column `SIZE / 2 + 1` and requires
  `SIZE >= 3`.
- `--show-grid` prints the final grid after the summary. Omit it for summary only.
- `--time` appends `elapsed_seconds=<seconds>` after the summary and any grid.
  It uses `std::chrono::steady_clock` to measure all requested updates and swaps,
  after both grids are initialized and before cell counting or output. Without
  this flag, successful output is unchanged.
- `--thread-info` is available only in `wildfire_omp`. After the simulation and
  outside the timed update window, it creates an OpenMP team and reports its
  actual size, every thread's OpenMP place, and the logical processors in that
  place. With `OMP_PLACES=cores`, each place represents one physical core.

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
for the 64-thread, one-thread-per-physical-core case. It stops before building
or measuring if the allocation is smaller.
Run the script itself through `srun` so its hostname and CPU details describe
the compute node rather than a login node. Do not add `--show-grid` to
performance runs.

Before timing, the script compares complete serial and 64-thread OpenMP grids
for a 5 by 5 open-grid case, a 5 by 5 firebreak case, and a 129 by 129 open-grid
case after 100 steps. These checks do not use `--time`. Their full outputs and
diffs are retained under `correctness/`; the 129 by 129 comparison includes all
16,641 cells, not just state totals.

The script also runs one untimed placement probe at each requested thread count
with the same `OMP_DYNAMIC=false`, `OMP_PROC_BIND=close`, and `OMP_PLACES=cores`
settings used for measurements. `thread-teams.csv` records the requested and
actual team sizes and number of distinct core places. `thread-placement.csv`
maps every OpenMP thread to its core place and logical processor IDs; the
per-CPU table in `node.txt` maps those IDs to physical core and socket IDs.
Per-probe raw output is retained in `thread-placement-threads*.txt`. The script
stops before timing if the runtime creates a different team size than requested;
under Slurm, it also requires one distinct core place per OpenMP thread.

Each invocation creates a new directory under `results/`, named with its UTC
timestamp, node, Slurm job ID, and process ID. It refuses to reuse an existing
directory. All 160 timed program invocations have separate output files, and
`raw-results.txt` contains the same labeled outputs and exact commands in one
file. Each timed OpenMP process runs its own placement probe only after its
elapsed time has been captured, and its raw file retains that team/core map.
`timings.csv` retains every elapsed time in tabular form, together with the
requested and observed team sizes. `averages.csv` reports the arithmetic mean
and sample standard deviation (denominator `repetitions - 1`) for every
executable, size, and thread-count configuration, plus speedup computed against
the serial average for the same grid size. The directory also contains the
verbose Release build log, `CMakeCache.txt`, compiler version, loaded modules,
Git revision and status, Slurm environment, threading settings, and node/CPU
details. The optional first and second script arguments select a build directory
and results parent directory, respectively.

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

The complete reference grids are in `Wildfire_Serial_Codex_Brief.md`. Useful
checks after building:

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
