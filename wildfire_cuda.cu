#include <cuda_runtime.h>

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
#include <utility>
#include <vector>

enum class Cell : unsigned char {
    Vegetation,
    Burning,
    Burned,
    Nonburnable
};
static_assert(sizeof(Cell) == 1, "Each cell must occupy one byte.");

constexpr unsigned int kDefaultBlockSize = 256;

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

__global__ void advance_one_step(const Cell* current, Cell* next,
                                 std::size_t size, std::size_t cell_count) {
    const std::size_t index =
        static_cast<std::size_t>(blockIdx.x) * blockDim.x + threadIdx.x;
    if (index >= cell_count) {
        return;
    }

    const std::size_t row = index / size;
    const std::size_t column = index % size;
    const Cell cell = current[index];
    next[index] = cell;

    if (cell == Cell::Burning) {
        next[index] = Cell::Burned;
    } else if (cell == Cell::Vegetation) {
        const bool burning_neighbor =
            (row > 0 && current[index - size] == Cell::Burning) ||
            (row + 1 < size && current[index + size] == Cell::Burning) ||
            (column > 0 && current[index - 1] == Cell::Burning) ||
            (column + 1 < size && current[index + 1] == Cell::Burning);
        if (burning_neighbor) {
            next[index] = Cell::Burning;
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
              << "Usage: wildfire_cuda SIZE STEPS [--firebreak] [--show-grid]"
                 " [--time] [--block-size 128|256|512]\n";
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

bool cuda_ok(cudaError_t result, const char* operation) {
    if (result == cudaSuccess) {
        return true;
    }
    std::cerr << "CUDA error during " << operation << ": "
              << cudaGetErrorString(result) << '\n';
    return false;
}

struct DeviceGrids {
    Cell* current = nullptr;
    Cell* next = nullptr;

    ~DeviceGrids() {
        if (current != nullptr) {
            cudaFree(current);
        }
        if (next != nullptr) {
            cudaFree(next);
        }
    }

    bool release() {
        bool success = true;
        if (current != nullptr) {
            success = cuda_ok(cudaFree(current), "freeing the current grid") && success;
            current = nullptr;
        }
        if (next != nullptr) {
            success = cuda_ok(cudaFree(next), "freeing the next grid") && success;
            next = nullptr;
        }
        return success;
    }
};

int main(int argc, char* argv[]) {
    if (argc < 3) {
        return argument_error("SIZE and STEPS are required.");
    }

    std::size_t size = 0;
    std::size_t steps = 0;
    if (!parse_nonnegative_integer(argv[1], size) || size == 0) {
        return argument_error(
            "SIZE must be a positive decimal integer within the std::size_t range.");
    }
    if (!parse_nonnegative_integer(argv[2], steps)) {
        return argument_error(
            "STEPS must be a nonnegative decimal integer within the std::size_t range.");
    }

    bool firebreak = false;
    bool show_grid = false;
    bool time = false;
    unsigned int block_size = kDefaultBlockSize;
    bool block_size_set = false;
    for (int argument = 3; argument < argc; ++argument) {
        const std::string_view flag = argv[argument];
        if (flag == "--firebreak") {
            if (firebreak) return argument_error("Duplicate --firebreak flag.");
            firebreak = true;
        } else if (flag == "--show-grid") {
            if (show_grid) return argument_error("Duplicate --show-grid flag.");
            show_grid = true;
        } else if (flag == "--time") {
            if (time) return argument_error("Duplicate --time flag.");
            time = true;
        } else if (flag == "--block-size") {
            if (++argument >= argc) {
                return argument_error("--block-size requires a value: 128, 256, or 512.");
            }
            if (block_size_set) {
                return argument_error("Duplicate --block-size option.");
            }
            block_size_set = true;
            const std::string_view value = argv[argument];
            if (value == "128") block_size = 128;
            else if (value == "256") block_size = 256;
            else if (value == "512") block_size = 512;
            else return argument_error("--block-size must be 128, 256, or 512.");
        } else {
            return argument_error(
                "Unknown option; use --firebreak, --show-grid, --time, or --block-size.");
        }
    }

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
        std::vector<Cell> host_grid = make_initial_grid(size, firebreak);
        DeviceGrids device;
        cudaDeviceProp properties{};
        int device_id = 0;
        if (!cuda_ok(cudaGetDevice(&device_id), "selecting the CUDA device") ||
            !cuda_ok(cudaGetDeviceProperties(&properties, device_id),
                     "querying the CUDA device")) {
            return EXIT_FAILURE;
        }

        if (block_size > static_cast<unsigned int>(properties.maxThreadsDim[0]) ||
            block_size > static_cast<unsigned int>(properties.maxThreadsPerBlock)) {
            std::cerr << "Error: --block-size " << block_size
                      << " exceeds this device's thread limit of "
                      << properties.maxThreadsPerBlock << " threads per block.\n";
            return EXIT_FAILURE;
        }
        const std::size_t block_count =
            (cell_count - 1) / block_size + 1;
        if (block_count > static_cast<std::size_t>(properties.maxGridSize[0])) {
            std::cerr << "Error: the grid requires more CUDA blocks than the device supports.\n";
            return EXIT_FAILURE;
        }
        const std::size_t bytes = cell_count * sizeof(Cell);
        if (!cuda_ok(cudaMalloc(reinterpret_cast<void**>(&device.current), bytes),
                     "allocating the current grid") ||
            !cuda_ok(cudaMalloc(reinterpret_cast<void**>(&device.next), bytes),
                     "allocating the next grid")) {
            return EXIT_FAILURE;
        }

        using Clock = std::chrono::steady_clock;
        const auto host_to_host_start = Clock::now();
        const auto upload_start = Clock::now();
        if (!cuda_ok(cudaMemcpy(device.current, host_grid.data(), bytes,
                                cudaMemcpyHostToDevice),
                     "uploading the initial grid")) {
            return EXIT_FAILURE;
        }
        if (!cuda_ok(cudaDeviceSynchronize(),
                     "waiting for the initial grid upload")) {
            return EXIT_FAILURE;
        }
        const auto upload_stop = Clock::now();

        const auto update_start = Clock::now();
        for (std::size_t step = 0; step < steps; ++step) {
            advance_one_step<<<static_cast<unsigned int>(block_count), block_size>>>(
                device.current, device.next, size, cell_count);
            if (!cuda_ok(cudaGetLastError(), "launching an update kernel")) {
                return EXIT_FAILURE;
            }
            std::swap(device.current, device.next);
        }
        if (!cuda_ok(cudaDeviceSynchronize(), "executing the update loop")) {
            return EXIT_FAILURE;
        }
        const auto update_stop = Clock::now();

        const auto download_start = Clock::now();
        if (!cuda_ok(cudaMemcpy(host_grid.data(), device.current, bytes,
                                cudaMemcpyDeviceToHost),
                     "downloading the final grid")) {
            return EXIT_FAILURE;
        }
        const auto download_stop = Clock::now();
        const auto host_to_host_stop = download_stop;

        if (!device.release()) {
            return EXIT_FAILURE;
        }
        print_result(host_grid, size, steps, show_grid);
        if (time) {
            const auto seconds = [](Clock::duration duration) {
                return std::chrono::duration<double>(duration).count();
            };
            const double update_seconds = seconds(update_stop - update_start);
            std::cout << "gpu_model=" << properties.name << '\n'
                      << "cuda_block_dimensions=" << block_size << "x1x1\n"
                      << "cuda_grid_dimensions=" << block_count << "x1x1\n"
                      << "upload_seconds=" << seconds(upload_stop - upload_start) << '\n'
                      << "elapsed_seconds=" << update_seconds << '\n'
                      << "update_loop_seconds=" << update_seconds << '\n'
                      << "download_seconds=" << seconds(download_stop - download_start) << '\n'
                      << "host_input_to_host_result_seconds="
                      << seconds(host_to_host_stop - host_to_host_start) << '\n';
        }
    } catch (const std::bad_alloc&) {
        std::cerr << "Error: insufficient host memory for the grid.\n";
        return EXIT_FAILURE;
    } catch (const std::length_error&) {
        std::cerr << "Error: the grid exceeds the supported allocation size.\n";
        return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
}
