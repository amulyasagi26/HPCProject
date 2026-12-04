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

Usage: `wildfire SIZE STEPS [--firebreak] [--show-grid]`

- `SIZE` is a positive decimal integer; the grid has `SIZE * SIZE` cells.
- `STEPS` is a nonnegative decimal integer; zero prints the initialized state.
- `--firebreak` adds a full-height wall in column `SIZE / 2 + 1` and requires
  `SIZE >= 3`.
- `--show-grid` prints the final grid after the summary. Omit it for summary only.

The flags may appear in either order after the two numbers, once each. Numbers
must contain only decimal digits, fit in `std::size_t`, and have no sign or
whitespace. The cell count must fit in `std::size_t` and the vector's maximum
size. Available memory also limits the grid size; the simulation stores two
one-byte-per-cell grids. Invalid input or a reported allocation failure produces
an explanation on standard error and a nonzero exit status.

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
```
