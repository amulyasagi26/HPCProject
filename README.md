# Serial wildfire simulation

A deterministic, single-threaded C++17 simulation for CSC 746. It uses only the
C++ standard library. Build it with a C++17 compiler and CMake 3.16 or newer.

## Build and run

From the project directory:

```sh
cmake -S . -B build
cmake --build build
./build/wildfire 5 1 --show-grid
./build/wildfire 5 1 --firebreak --show-grid
./build/wildfire 512 100
```

Usage: `wildfire SIZE STEPS [--firebreak] [--show-grid] [--time]`

- `SIZE` is a positive decimal integer; the grid has `SIZE * SIZE` cells.
- `STEPS` is a nonnegative decimal integer; zero prints the initialized state.
- `--firebreak` adds a full-height wall in column `SIZE / 2 + 1` and requires
  `SIZE >= 3`.
- `--show-grid` prints the final grid after the summary. Omit it for summary only.
- `--time` appends `elapsed_seconds=<seconds>` after the summary and any grid.
  It uses `std::chrono::steady_clock` to measure all requested updates and swaps,
  after both grids are initialized and before cell counting or output. Without
  this flag, successful output is unchanged.

The flags may appear in any order after the two numbers, once each. Repeated
flags, including `--time`, are argument errors. Numbers
must contain only decimal digits, fit in `std::size_t`, and have no sign or
whitespace. The cell count must fit in `std::size_t` and the vector's maximum
size. Available memory also limits the grid size; the simulation stores two
one-byte-per-cell grids. Invalid input or a reported allocation failure produces
an explanation on standard error and a nonzero exit status.

## Serial performance measurements on Perlmutter

Build an optimized executable with the compiler environment you intend to use:

```sh
cmake -S . -B build-release -DCMAKE_BUILD_TYPE=Release
cmake --build build-release --verbose
```

Run measurements inside a Perlmutter compute-node allocation obtained using
your project's allocation and scheduling instructions. Run one serial process
at a time, using the same compiler, build, and node configuration for all sizes.
Do not use `--show-grid` for measurements. The following repeats each 100-step
run five times and saves every raw time with its grid size and repetition:

```sh
mkdir -p results
for size in 512 1024 2048 4096; do
    for repeat in 1 2 3 4 5; do
        printf 'size=%s repeat=%s\n' "$size" "$repeat" >> results/serial-times.txt
        ./build-release/wildfire "$size" 100 --time >> results/serial-times.txt
    done
done
```

Save the raw times, not just averages, together with the compiler name/version,
actual build flags, loaded modules, source revision, and node information
(hostname, CPU model, and allocation details). For example, collect the following
on the compute node and retain the verbose build log with the results:

```sh
cmake --build build-release --clean-first --verbose > results/build.log 2>&1
cp build-release/CMakeCache.txt results/CMakeCache.txt
git rev-parse HEAD > results/source-revision.txt
module list > results/modules.txt 2>&1
hostname > results/node.txt
uname -a >> results/node.txt
lscpu >> results/node.txt
env | sort | sed -n '/^SLURM_/p' > results/allocation.txt
```

Also run the compiler recorded as `CMAKE_CXX_COMPILER` in the cache with
`--version` and save its output as `results/compiler.txt`; if it is a compiler
wrapper, record the underlying compiler version too. Use a separate results
directory for each measurement session to avoid mixing configurations. These
times cover the serial update loop only, not initialization or total job runtime.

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
