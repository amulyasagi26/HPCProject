# Build a serial wildfire simulation in C++

**CSC 746 · Implementation brief for Codex**

## Task

Write an original, single-threaded C++17 program named `wildfire`. It simulates a fire spreading across a square grid in discrete steps. Given the same starting grid and step count, it must produce exactly the same final grid every time. This program will be the reference for checking later versions of the course project. The deliverable for this milestone ends at the working serial simulation.

Keep the implementation small enough for a student familiar with C to explain and modify. Use ordinary functions, loops, and the C++ standard library. Put the terrain setup in one function and the rules for advancing a step in another. Write the implementation from this specification. It requires no third-party simulation code, external terrain data, or cluster access.

## 1. Define the landscape

Use an `L × L` grid. Rows and columns both start at zero. Row zero is at the top, and column zero is at the left. Each cell has exactly one of four states.

| Symbol for printing | State | Meaning |
|---|---|---|
| `.` | Vegetation | Can catch fire |
| `F` | Burning | Can ignite a neighbor during this step |
| `x` | Burned | Has finished burning |
| `#` | Non-burnable | Acts as a firebreak |

**Default terrain.** Fill the grid with vegetation. Set exactly one cell, at row `L / 2` and column `L / 2`, to burning. Use integer division. On a 4 × 4 grid the ignition cell is therefore `(2, 2)`. This initialized grid is **step 0**.

**Firebreak option.** Keep the same ignition point and place a continuous vertical wall of non-burnable cells in column `L / 2 + 1`, immediately to its right. Fill that column from the top row to the bottom row. This option requires `L >= 3` so the wall fits. On a 5 × 5 grid the fire starts in column 2, the wall occupies column 3, and column 4 has vegetation behind the wall. These two built-in layouts let the student change the terrain without changing the spread rules.

## 2. Advance one step

For a vegetation cell, examine its north, south, west, and east neighbors in the **current** grid. Only neighbors whose coordinates lie inside the grid participate. At a corner there are two neighbors on grids of size two or larger. A 1 × 1 grid has none. Diagonal cells and cells on the opposite edge cannot ignite a cell directly.

| State at step t | Condition at step t | State at step t + 1 |
|---|---|---|
| Vegetation | At least one neighbor is burning | Burning |
| Vegetation | All valid neighbors are other than burning | Vegetation |
| Burning | Always | Burned |
| Burned | Always | Burned |
| Non-burnable | Always | Non-burnable |

Use two equally sized arrays named `current` and `next`. For each cell, read from `current` and write its new state into the corresponding location in `next`. Assign every destination cell, including unchanged cells. After completing the entire grid, swap the two arrays. A newly ignited cell can first ignite its neighbors during the following step. This limits the fire to one grid edge of travel per step regardless of the order in which cells are visited.

```text
current = initial terrain
allocate next with the same dimensions
repeat exactly STEPS times
    for each row
        for each column
            read the cell and any needed neighbors from current
            assign its state for the next step into next
    swap current and next
print the result from current
```

## 3. Organize the C++ code

Use a flat array such as `std::vector<Cell>` for each grid. A small enumeration can name the four states. Use `row * L + column` to find a cell. Traverse rows in the outer loop and columns in the inner loop so consecutive iterations visit adjacent entries. Check a neighbor's row or column before calculating its index. In particular, a cell at the end of a row has no eastern neighbor.

| Suggested function | Responsibility |
|---|---|
| `make_initial_grid(size, firebreak)` | Build and return the chosen terrain. Edit this function to move the ignition point or change the wall. |
| `advance_one_step(current, next, size)` | Read the current grid through a constant reference and fill the preallocated next grid by reference. Edit this function to change the spread rules. |
| `main` | Read the arguments, allocate the two grids once, run the step loop, swap grids after each step, and produce the final output. |

Keep printing and state counting outside the update loop. Complete the requested number of steps even when all burning cells have died out. That gives the same amount of grid traversal for every run with the same size and step count.

## 4. Build and run

Deliver `wildfire.cpp`, a `CMakeLists.txt` that builds the C++17 executable `wildfire`, and a short `README.md` explaining the symbols, the commands below, and where to edit the terrain and rules.

```sh
cmake -S . -B build
cmake --build build
./build/wildfire 5 1 --show-grid
./build/wildfire 5 1 --firebreak --show-grid
./build/wildfire 512 100
```

The first argument is the grid side length, a positive integer. The second is the number of steps, a nonnegative integer. The two optional flags may appear in either order. Check the arguments before allocating memory. For invalid input, including non-integers, values outside the supported range, missing arguments, unknown flags, or a firebreak that will not fit, print a short explanation to standard error and exit with a nonzero status. Check that the cell count `L * L` is representable before using it to allocate the vectors.

On success, print one final summary with the counts in the order shown below. With `--show-grid`, append exactly `L` rows of `L` symbols each. Without that flag the summary is sufficient, including for a large grid. All counts refer to the printed final state and must sum to `L * L`.

Expected output of `./build/wildfire 5 1 --show-grid` follows.

```text
size=5 steps=1 vegetation=20 burning=4 burned=1 nonburnable=0
.....
..F..
.FxF.
..F..
.....
```

## 5. Check the implementation against known answers

Use the small runs below as acceptance criteria. Compare the cell positions as well as the totals. The examples were worked out from the rules and can be used to check the first build.

**Open ground, 5 × 5.** Each table entry is one complete row of the expected printed grid. Run the program separately with 0, 1, and 2 steps and `--show-grid`.

| Row | Step 0 | Step 1 | Step 2 |
|---:|---|---|---|
| 0 | `.....` | `.....` | `..F..` |
| 1 | `.....` | `..F..` | `.FxF.` |
| 2 | `..F..` | `.FxF.` | `FxxxF` |
| 3 | `.....` | `..F..` | `.FxF.` |
| 4 | `.....` | `.....` | `..F..` |

At step 2, expect **12 vegetation, 8 burning, 5 burned, and 0 non-burnable**. The four diagonal neighbors of the original ignition point first burn at step 2. If they burn at step 1, check the neighbor list and whether the update reads a value it has just written.

**Firebreak, 5 × 5.** Run `./build/wildfire 5 6 --firebreak --show-grid`. By step 6, all 15 cells to the left of the wall have finished burning. The five cells to the right are still vegetation. Every row of the final grid is `xxx#.`. Expect **5 vegetation, 0 burning, 15 burned, and 5 non-burnable**. Fire appearing on the far right points to a boundary or wall-handling error.

| Additional run | Expected behavior |
|---|---|
| `wildfire 1 0 --show-grid` | The only cell is `F`. |
| `wildfire 1 1 --show-grid` | The only cell is `x`. |
| `wildfire 1 2 --show-grid` | The cell is still `x`. |
| `wildfire 4 0 --show-grid` | The only `F` is in row 2, column 2. |
| `wildfire 5 2` | The counts match the illustrated step 2 and only the summary is printed. |
| `wildfire 0 2`, `wildfire 5 -1`, or `wildfire 2 1 --firebreak` | Each prints an explanatory error and exits unsuccessfully. |

## 6. Handoff

Give the student the three project files, exact build and run commands, and a short account of the checks actually performed. Identify the function that chooses the starting terrain and the function that applies the spread rule. Report any discrepancy between actual and expected output. The serial milestone is complete once a fresh CMake build produces the executable and the small runs reproduce the grids and counts above.
