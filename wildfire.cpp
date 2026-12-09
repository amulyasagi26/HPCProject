#include <charconv>
#include <chrono>
#include <cstddef>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <new>
#include <stdexcept>
#include <string_view>
#include <system_error>
#include <vector>

#ifdef WILDFIRE_USE_OPENMP
#include <omp.h>
#endif

enum class Cell : unsigned char {
    Vegetation,
    Burning,
    Burned,
    Nonburnable
};

// Change the ignition point or firebreak here to define a different terrain.
std::vector<Cell> make_initial_grid(std::size_t size, bool firebreak) {
    std::vector<Cell> grid(size * size, Cell::Vegetation);
    grid[(size / 2) * size + size / 2] = Cell::Burning;

    if (firebreak) {
        const std::size_t wall_column = size / 2 + 1;
        for (std::size_t row = 0; row < size; ++row) {
            grid[row * size + wall_column] = Cell::Nonburnable;
        }
    }
    return grid;
}

// Read only from current; every next cell is assigned before the grids swap.
void advance_one_step(const std::vector<Cell>& current,
                      std::vector<Cell>& next, std::size_t size) {
#ifdef WILDFIRE_USE_OPENMP
    #pragma omp parallel for schedule(static)
#endif
    for (std::size_t row = 0; row < size; ++row) {
        for (std::size_t column = 0; column < size; ++column) {
            const std::size_t index = row * size + column;
            next[index] = current[index];

            if (current[index] == Cell::Burning) {
                next[index] = Cell::Burned;
            } else if (current[index] == Cell::Vegetation) {
                // Check coordinates before indexing; edges never wrap around.
                const bool burning_neighbor =
                    (row > 0 &&
                     current[(row - 1) * size + column] == Cell::Burning) ||
                    (row + 1 < size &&
                     current[(row + 1) * size + column] == Cell::Burning) ||
                    (column > 0 &&
                     current[row * size + column - 1] == Cell::Burning) ||
                    (column + 1 < size &&
                     current[row * size + column + 1] == Cell::Burning);

                if (burning_neighbor) {
                    next[index] = Cell::Burning;
                }
            }
        }
    }
}

bool parse_nonnegative_integer(std::string_view text, std::size_t& value) {
    if (text.empty()) {
        return false;
    }
    const auto result =
        std::from_chars(text.data(), text.data() + text.size(), value);
    return result.ec == std::errc{} && result.ptr == text.data() + text.size();
}

int argument_error(std::string_view message) {
    std::cerr << "Error: " << message << '\n'
              << "Usage: wildfire SIZE STEPS [--firebreak] [--show-grid] [--time]"
                 " [--thread-info]\n";
    return EXIT_FAILURE;
}

char cell_symbol(Cell cell) {
    switch (cell) {
        case Cell::Vegetation: return '.';
        case Cell::Burning: return 'F';
        case Cell::Burned: return 'x';
        case Cell::Nonburnable: return '#';
    }
    return '?';
}

void print_result(const std::vector<Cell>& grid, std::size_t size,
                  std::size_t steps, bool show_grid) {
    std::size_t vegetation = 0;
    std::size_t burning = 0;
    std::size_t burned = 0;
    std::size_t nonburnable = 0;
    for (Cell cell : grid) {
        switch (cell) {
            case Cell::Vegetation: ++vegetation; break;
            case Cell::Burning: ++burning; break;
            case Cell::Burned: ++burned; break;
            case Cell::Nonburnable: ++nonburnable; break;
        }
    }

    std::cout << "size=" << size << " steps=" << steps
              << " vegetation=" << vegetation << " burning=" << burning
              << " burned=" << burned << " nonburnable=" << nonburnable << '\n';
    if (show_grid) {
        for (std::size_t row = 0; row < size; ++row) {
            for (std::size_t column = 0; column < size; ++column) {
                std::cout << cell_symbol(grid[row * size + column]);
            }
            std::cout << '\n';
        }
    }
}

#ifdef WILDFIRE_USE_OPENMP
// Run outside the timed update loop. OMP_PLACES=cores makes each reported place
// a physical core; its processor list identifies the logical CPUs in that core.
void print_openmp_thread_info() {
    const int maximum_threads = omp_get_max_threads();
    const int number_of_places = omp_get_num_places();
    std::vector<int> thread_places(static_cast<std::size_t>(maximum_threads), -1);
    int actual_threads = 0;

    #pragma omp parallel shared(actual_threads, thread_places)
    {
        const int thread = omp_get_thread_num();
        thread_places[static_cast<std::size_t>(thread)] = omp_get_place_num();
        #pragma omp single
        actual_threads = omp_get_num_threads();
    }

    std::cout << "openmp_max_threads=" << maximum_threads << '\n'
              << "openmp_team_size=" << actual_threads << '\n'
              << "openmp_dynamic=" << omp_get_dynamic() << '\n'
              << "openmp_num_places=" << number_of_places << '\n';
    for (int thread = 0; thread < actual_threads; ++thread) {
        const int place = thread_places[static_cast<std::size_t>(thread)];
        std::cout << "openmp_thread=" << thread << " place=" << place
                  << " logical_processors=";
        if (place < 0 || place >= number_of_places) {
            std::cout << "unavailable\n";
            continue;
        }

        const int processor_count = omp_get_place_num_procs(place);
        std::vector<int> processors(static_cast<std::size_t>(processor_count));
        omp_get_place_proc_ids(place, processors.data());
        for (int processor = 0; processor < processor_count; ++processor) {
            if (processor != 0) {
                std::cout << ';';
            }
            std::cout << processors[static_cast<std::size_t>(processor)];
        }
        std::cout << '\n';
    }
}
#endif

int main(int argc, char* argv[]) {
    if (argc < 3) {
        return argument_error("SIZE and STEPS are required.");
    }

    std::size_t size = 0;
    std::size_t steps = 0;
    if (!parse_nonnegative_integer(argv[1], size) || size == 0) {
        return argument_error("SIZE must be a positive decimal integer within the std::size_t range.");
    }
    if (!parse_nonnegative_integer(argv[2], steps)) {
        return argument_error("STEPS must be a nonnegative decimal integer within the std::size_t range.");
    }

    bool firebreak = false;
    bool show_grid = false;
    bool time = false;
    bool thread_info = false;
    for (int argument = 3; argument < argc; ++argument) {
        const std::string_view flag = argv[argument];
        if (flag == "--firebreak") {
            if (firebreak) {
                return argument_error("Duplicate --firebreak flag.");
            }
            firebreak = true;
        } else if (flag == "--show-grid") {
            if (show_grid) {
                return argument_error("Duplicate --show-grid flag.");
            }
            show_grid = true;
        } else if (flag == "--time") {
            if (time) {
                return argument_error("Duplicate --time flag.");
            }
            time = true;
        } else if (flag == "--thread-info") {
            if (thread_info) {
                return argument_error("Duplicate --thread-info flag.");
            }
            thread_info = true;
        } else {
            return argument_error(
                "Unknown option; use --firebreak, --show-grid, --time, or --thread-info.");
        }
    }

#ifndef WILDFIRE_USE_OPENMP
    if (thread_info) {
        return argument_error("--thread-info requires the wildfire_omp executable.");
    }
#endif
    if (firebreak && size < 3) {
        return argument_error("--firebreak requires SIZE >= 3.");
    }
    if (size > std::numeric_limits<std::size_t>::max() / size) {
        return argument_error("SIZE * SIZE exceeds the supported cell count.");
    }
    const std::size_t cell_count = size * size;
    if (cell_count > std::vector<Cell>().max_size()) {
        return argument_error("The grid exceeds the maximum vector size.");
    }

    try {
        std::vector<Cell> current = make_initial_grid(size, firebreak);
        std::vector<Cell> next(cell_count);

        const auto start = time ? std::chrono::steady_clock::now()
                                : std::chrono::steady_clock::time_point{};
        // Always perform exactly STEPS full traversals, even after extinction.
        for (std::size_t step = 0; step < steps; ++step) {
            advance_one_step(current, next, size);
            current.swap(next);
        }
        const double elapsed_seconds = time
            ? std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count()
            : 0.0;
        print_result(current, size, steps, show_grid);
        if (time) {
            std::cout << "elapsed_seconds=" << elapsed_seconds << '\n';
        }
#ifdef WILDFIRE_USE_OPENMP
        if (thread_info) {
            print_openmp_thread_info();
        }
#endif
    } catch (const std::bad_alloc&) {
        std::cerr << "Error: insufficient memory for the two grids.\n";
        return EXIT_FAILURE;
    } catch (const std::length_error&) {
        std::cerr << "Error: the grid exceeds the supported allocation size.\n";
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
