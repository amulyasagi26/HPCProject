#include <mpi.h>
#include <cuda_runtime.h>

#include <charconv>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <limits>
#include <iomanip>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

#include <unistd.h>

enum class Cell : unsigned char { Vegetation, Burning, Burned, Nonburnable };

__global__ void advance_strip(const Cell* current, Cell* next,
                              std::size_t local_rows, std::size_t global_columns,
                              std::size_t global_row_offset,
                              std::size_t global_rows) {
    const std::size_t index = static_cast<std::size_t>(blockIdx.x) * blockDim.x + threadIdx.x;
    const std::size_t local_cell_count = local_rows * global_columns;
    if (index >= local_cell_count) return;

    const std::size_t local_row = index / global_columns;
    const std::size_t column = index % global_columns;
    const std::size_t global_row = global_row_offset + local_row;
    const std::size_t device_index = (local_row + 1) * global_columns + column;
    const Cell cell = current[device_index];
    next[device_index] = cell;

    if (cell == Cell::Burning) {
        next[device_index] = Cell::Burned;
    } else if (cell == Cell::Vegetation) {
        const bool burning_neighbor =
            (global_row > 0 && current[device_index - global_columns] == Cell::Burning) ||
            (global_row + 1 < global_rows && current[device_index + global_columns] == Cell::Burning) ||
            (column > 0 && current[device_index - 1] == Cell::Burning) ||
            (column + 1 < global_columns && current[device_index + 1] == Cell::Burning);
        if (burning_neighbor) next[device_index] = Cell::Burning;
    }
}

bool parse_local_id(const char* text, int& value) {
    if (!text || !text[0]) return false;
    char* end=nullptr;
    long parsed=std::strtol(text,&end,10);
    if (end==text || *end!='\0' || parsed<0 || parsed>std::numeric_limits<int>::max()) return false;
    value=static_cast<int>(parsed);
    return true;
}

bool parse(std::string_view text, std::size_t& value) {
    if (text.empty()) return false;
    auto r = std::from_chars(text.data(), text.data() + text.size(), value);
    return r.ec == std::errc{} && r.ptr == text.data() + text.size();
}

bool cuda_ok(cudaError_t e, const char* operation) {
    if (e == cudaSuccess) return true;
    std::cerr << "CUDA error during " << operation << ": " << cudaGetErrorString(e) << '\n';
    return false;
}

std::vector<Cell> make_initial(std::size_t rows, std::size_t columns,
                               std::size_t row_offset, std::size_t local_rows,
                               bool firebreak) {
    std::vector<Cell> grid(local_rows * columns, Cell::Vegetation);
    const std::size_t ignition_row = rows / 2;
    const std::size_t ignition_column = columns / 2;
    for (std::size_t lr = 0; lr < local_rows; ++lr) {
        const std::size_t gr = row_offset + lr;
        for (std::size_t c = 0; c < columns; ++c) {
            if (gr == ignition_row && c == ignition_column)
                grid[lr * columns + c] = Cell::Burning;
            if (firebreak && gr < rows && c == columns / 2 + 1)
                grid[lr * columns + c] = Cell::Nonburnable;
        }
    }
    return grid;
}

char symbol(Cell c) { switch(c) {case Cell::Vegetation:return '.';case Cell::Burning:return 'F';case Cell::Burned:return 'x';case Cell::Nonburnable:return '#';} return '?'; }

int argument_error(const char* message) {
    std::cerr << "Error: " << message << '\n'
              << "Usage: wildfire_mpi_cuda ROWS COLUMNS STEPS [--firebreak] [--show-grid] [--time] [--block-size 128|256|512] [--diagnostic]\n";
    return EXIT_FAILURE;
}

int main(int argc, char** argv) {
    int mpi_provided = 0;
    if (MPI_Init_thread(&argc, &argv, MPI_THREAD_FUNNELED, &mpi_provided) != MPI_SUCCESS) return EXIT_FAILURE;
    int rank = 0, ranks = 0;
    MPI_Comm_rank(MPI_COMM_WORLD, &rank); MPI_Comm_size(MPI_COMM_WORLD, &ranks);

    if (argc < 4) { if (rank == 0) argument_error("ROWS, COLUMNS, and STEPS are required."); MPI_Finalize(); return EXIT_FAILURE; }
    std::size_t rows = 0, columns = 0, steps = 0;
    if (!parse(argv[1], rows) || rows == 0 || !parse(argv[2], columns) || columns == 0 || !parse(argv[3], steps)) {
        if (rank == 0) argument_error("ROWS and COLUMNS must be positive; STEPS must be nonnegative decimal integers.");
        MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE;
    }

    bool firebreak=false, show_grid=false, time=false, diagnostic=false;
    bool block_size_set=false;
    unsigned block_size=256;
    for (int i=4;i<argc;++i) {
        std::string_view a=argv[i];
        if (a=="--firebreak") { if(firebreak) { if(rank==0) argument_error("Duplicate --firebreak."); MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); } firebreak=true; }
        else if(a=="--show-grid") show_grid=true;
        else if(a=="--time") time=true;
        else if(a=="--diagnostic") diagnostic=true;
        else if(a=="--block-size") { if(block_size_set){if(rank==0)argument_error("Duplicate --block-size.");MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);} block_size_set=true; if(++i>=argc) { if(rank==0) argument_error("--block-size requires 128, 256, or 512."); MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);} std::string_view v=argv[i]; if(v=="128")block_size=128;else if(v=="256")block_size=256;else if(v=="512")block_size=512;else {if(rank==0)argument_error("Unsupported block size.");MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);} }
        else { if(rank==0)argument_error("Unknown option.");MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); }
    }

    if (firebreak && columns < 3) {
        if (rank == 0) std::cerr << "Error: --firebreak requires at least 3 columns.\n";
        MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE;
    }
    if (static_cast<std::size_t>(ranks) > rows) {
        if (rank == 0) std::cerr << "Error: rank count exceeds global row count; unsupported configuration.\n";
        MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE;
    }

    const std::size_t rows_per_rank = rows / static_cast<std::size_t>(ranks);
    const std::size_t extra_rows = rows % static_cast<std::size_t>(ranks);
    const std::size_t local_rows = rows_per_rank + (static_cast<std::size_t>(rank) < extra_rows ? 1 : 0);
    const std::size_t row_offset = static_cast<std::size_t>(rank) * rows_per_rank +
        (static_cast<std::size_t>(rank) < extra_rows ? static_cast<std::size_t>(rank) : extra_rows);

    int cuda_device_count=0;
    if (!cuda_ok(cudaGetDeviceCount(&cuda_device_count), "querying CUDA devices") || cuda_device_count <= 0) { MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE; }
    const char* visible=getenv("CUDA_VISIBLE_DEVICES");
    char hostname[256]={}; gethostname(hostname,sizeof(hostname));

    int slurm_local_id=-1;
    int local_rank=-1;
    if (const char* s=getenv("SLURM_LOCALID")) {
        if (!parse_local_id(s, slurm_local_id)) {
            std::cerr << "Error: invalid SLURM_LOCALID='" << s << "' on rank " << rank << "\n";
            MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE;
        }
        if (cuda_device_count == 1) {
            local_rank = 0;
        } else {
            local_rank = slurm_local_id;
        }
    } else {
        std::vector<char> all_names(static_cast<std::size_t>(ranks)*MPI_MAX_PROCESSOR_NAME, '\0');
        if (MPI_Allgather(hostname, MPI_MAX_PROCESSOR_NAME, MPI_CHAR,
                          all_names.data(), MPI_MAX_PROCESSOR_NAME, MPI_CHAR,
                          MPI_COMM_WORLD) != MPI_SUCCESS) {
            MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE;
        }
        for (int r=0; r<ranks; ++r) {
            const char* peer=all_names.data()+static_cast<std::size_t>(r)*MPI_MAX_PROCESSOR_NAME;
            if (std::strncmp(peer,hostname,MPI_MAX_PROCESSOR_NAME)==0 && r<rank) ++local_rank;
        }
        ++local_rank;
    }
    if(local_rank<0 || local_rank>=cuda_device_count) { std::cerr << "Error: rank "<<rank<<" lacks a CUDA device mapping (local rank "<<local_rank<<", visible/available count "<<cuda_device_count<<").\n"; MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE; }
    if(!cuda_ok(cudaSetDevice(local_rank),"setting CUDA device") ) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}

    cudaDeviceProp prop{};
    int device=0;
    if(!cuda_ok(cudaGetDevice(&device),"getting CUDA device") || !cuda_ok(cudaGetDeviceProperties(&prop,device),"querying CUDA device") || block_size>static_cast<unsigned>(prop.maxThreadsPerBlock)) { std::cerr<<"Error: unsupported block size or CUDA device query failed.\n";MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE; }
    std::ostringstream uuid_stream;
    uuid_stream << std::hex << std::setfill('0');
    for (int byte=0; byte<16; ++byte) {
        if (byte==4 || byte==6 || byte==8 || byte==10) uuid_stream << '-';
        uuid_stream << std::setw(2)
                    << static_cast<unsigned>(static_cast<unsigned char>(prop.uuid.bytes[byte]));
    }
    const std::string uuid=uuid_stream.str();

    std::cout<<"mapping hostname="<<hostname<<" rank="<<rank<<" slurm_local_id="<<slurm_local_id<<" local_rank="<<local_rank<<" cuda_device_index="<<device<<" gpu_uuid="<<uuid<<" local_rows="<<local_rows<<" global_row_offset="<<row_offset<<" cuda_visible_devices="<<(visible?visible:"unset")<<"\n";

    if(rows>std::numeric_limits<std::size_t>::max()/columns ||
       local_rows>std::numeric_limits<std::size_t>::max()/columns) {std::cerr<<"Error: grid dimensions overflow.\n";MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
    const std::size_t local_data_rows=local_rows+2;
    if (local_data_rows > std::numeric_limits<std::size_t>::max()/columns) {
        std::cerr << "Error: local device grid dimensions overflow.\n";
        MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
    }
    const std::size_t local_cells=local_rows*columns;
    const std::size_t device_cells=local_data_rows*columns;
    if (device_cells > std::numeric_limits<std::size_t>::max()/sizeof(Cell) ||
        local_cells > std::numeric_limits<std::size_t>::max()/sizeof(Cell)) {
        std::cerr << "Error: grid byte allocation exceeds size_t range.\n";
        MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
    }

    Cell* d_current=nullptr; Cell* d_next=nullptr;
    if(!cuda_ok(cudaMalloc(&d_current,device_cells*sizeof(Cell)),"allocating current grid")||!cuda_ok(cudaMalloc(&d_next,device_cells*sizeof(Cell)),"allocating next grid")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}

    std::vector<Cell> local_initial=make_initial(rows,columns,row_offset,local_rows,firebreak);
    std::vector<Cell> host_result(local_cells);
    std::vector<Cell> halo_top(columns), halo_bottom(columns);

    using Clock=std::chrono::steady_clock;
    const auto init_start=Clock::now();
    std::vector<Cell> uploaded(device_cells,Cell::Vegetation);
    std::memcpy(uploaded.data()+columns,local_initial.data(),local_cells*sizeof(Cell));
    if(!cuda_ok(cudaMemcpy(d_current,uploaded.data(),device_cells*sizeof(Cell),cudaMemcpyHostToDevice),"uploading local grid")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
    if(!cuda_ok(cudaMemcpy(d_next,uploaded.data(),device_cells*sizeof(Cell),cudaMemcpyHostToDevice),"initializing next grid")||!cuda_ok(cudaDeviceSynchronize(),"synchronizing initialization")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
    double initialization=std::chrono::duration<double>(Clock::now()-init_start).count();

    double compute_seconds=0, staging_seconds=0, exchange_seconds=0;
    std::vector<Cell> received_top(columns), received_bottom(columns);
    if (MPI_Barrier(MPI_COMM_WORLD) != MPI_SUCCESS) { MPI_Abort(MPI_COMM_WORLD, EXIT_FAILURE); return EXIT_FAILURE; }
    const auto distributed_start=Clock::now();
    for(std::size_t step=0;step<steps;++step) {
        const auto stage_start=Clock::now();
        if(rank>0) {
            if(!cuda_ok(cudaMemcpy(halo_top.data(),d_current+columns,columns*sizeof(Cell),cudaMemcpyDeviceToHost),"copying top boundary") ) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        }
        if(rank+1<ranks) {
            if(!cuda_ok(cudaMemcpy(halo_bottom.data(),d_current+(local_rows)*columns,columns*sizeof(Cell),cudaMemcpyDeviceToHost),"copying bottom boundary") ) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        }
        if(diagnostic && !cuda_ok(cudaDeviceSynchronize(),"synchronizing diagnostic halo staging")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        staging_seconds+=std::chrono::duration<double>(Clock::now()-stage_start).count();

        if (columns > static_cast<std::size_t>(std::numeric_limits<int>::max())/sizeof(Cell)) {
            std::cerr << "Error: halo row exceeds MPI byte-count limit.\n";
            MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
        }
        const int boundary_bytes=static_cast<int>(columns*sizeof(Cell));
        const auto mpi_start=Clock::now();
        if(rank>0) {
            if(MPI_Sendrecv(halo_top.data(),boundary_bytes,MPI_BYTE,rank-1,0,
                            received_top.data(),boundary_bytes,MPI_BYTE,rank-1,0,
                            MPI_COMM_WORLD,MPI_STATUS_IGNORE)!=MPI_SUCCESS) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        }
        if(rank+1<ranks) {
            if(MPI_Sendrecv(halo_bottom.data(),boundary_bytes,MPI_BYTE,rank+1,0,
                            received_bottom.data(),boundary_bytes,MPI_BYTE,rank+1,0,
                            MPI_COMM_WORLD,MPI_STATUS_IGNORE)!=MPI_SUCCESS) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        }
        exchange_seconds+=std::chrono::duration<double>(Clock::now()-mpi_start).count();

        if(rank>0 && !cuda_ok(cudaMemcpy(d_current,received_top.data(),columns*sizeof(Cell),cudaMemcpyHostToDevice),"uploading top halo")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        if(rank+1<ranks && !cuda_ok(cudaMemcpy(d_current+(local_rows+1)*columns,received_bottom.data(),columns*sizeof(Cell),cudaMemcpyHostToDevice),"uploading bottom halo")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}

        const auto compute_start=Clock::now();
        if (local_cells > std::numeric_limits<std::size_t>::max()-block_size+1) {
            std::cerr << "Error: CUDA block count arithmetic overflow.\n";
            MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
        }
        const std::size_t blocks=(local_cells+block_size-1)/block_size;
        if (blocks > static_cast<std::size_t>(prop.maxGridSize[0])) {
            std::cerr << "Error: local grid requires more CUDA blocks than the device supports.\n";
            MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
        }
        advance_strip<<<static_cast<unsigned>(blocks),block_size>>>(d_current,d_next,local_rows,columns,row_offset,rows);
        if(!cuda_ok(cudaGetLastError(),"launching update kernel")||!cuda_ok(cudaDeviceSynchronize(),"waiting for update kernel")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        std::swap(d_current,d_next); compute_seconds+=std::chrono::duration<double>(Clock::now()-compute_start).count();
    }
    const double distributed=std::chrono::duration<double>(Clock::now()-distributed_start).count();

    const auto transfer_start=Clock::now();
    if(!cuda_ok(cudaMemcpy(host_result.data(),d_current+columns,local_cells*sizeof(Cell),cudaMemcpyDeviceToHost),"downloading final local grid")||!cuda_ok(cudaDeviceSynchronize(),"synchronizing final download")){MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
    const double final_transfer=std::chrono::duration<double>(Clock::now()-transfer_start).count();

    std::vector<Cell> gathered;
    std::vector<int> counts(static_cast<std::size_t>(ranks),0), offsets(static_cast<std::size_t>(ranks),0);
    if(local_cells*sizeof(Cell)>static_cast<std::size_t>(std::numeric_limits<int>::max())) {std::cerr<<"Error: local grid exceeds MPI byte-count limit.\n";MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
    int local_bytes=static_cast<int>(local_cells*sizeof(Cell));
    if (MPI_Gather(&local_bytes,1,MPI_INT,counts.data(),1,MPI_INT,0,MPI_COMM_WORLD)!=MPI_SUCCESS) {
        MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
    }
    if(rank==0){
        if (rows>std::numeric_limits<std::size_t>::max()/columns) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
        gathered.resize(rows*columns);
        int off=0;
        for(int r=0;r<ranks;++r){
            if(off>std::numeric_limits<int>::max()-counts[static_cast<std::size_t>(r)]) {MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE);return EXIT_FAILURE;}
            offsets[static_cast<std::size_t>(r)]=off;
            off+=counts[static_cast<std::size_t>(r)];
        }
    }
    if (MPI_Gatherv(host_result.data(),local_bytes,MPI_BYTE,gathered.data(),counts.data(),offsets.data(),MPI_BYTE,0,MPI_COMM_WORLD)!=MPI_SUCCESS) {
        MPI_Abort(MPI_COMM_WORLD,EXIT_FAILURE); return EXIT_FAILURE;
    }

    std::uint64_t boundary_sends = 0;
    if (rank > 0) boundary_sends += static_cast<std::uint64_t>(steps);
    if (rank + 1 < ranks) boundary_sends += static_cast<std::uint64_t>(steps);
    const std::uint64_t communication_bytes = boundary_sends * columns * sizeof(Cell) * 2;
    double per_rank[5]={distributed,compute_seconds,staging_seconds,exchange_seconds,final_transfer};
    double maxima[5]={}; MPI_Reduce(per_rank,maxima,5,MPI_DOUBLE,MPI_MAX,0,MPI_COMM_WORLD);

    if(rank==0) {
        std::cout<<"mpi_ranks="<<ranks<<" rows="<<rows<<" columns="<<columns<<" steps="<<steps<<"\n";
        std::cout<<"distributed_update_loop_seconds="<<maxima[0]<<"\n";
        std::cout<<"max_compute_seconds="<<maxima[1]<<"\n"<<"max_halo_staging_seconds="<<maxima[2]<<"\n"<<"max_mpi_exchange_seconds="<<maxima[3]<<"\n"<<"final_result_transfer_seconds="<<maxima[4]<<"\n";
        std::cout<<"initialization_seconds="<<initialization<<"\n";
        if(time) std::cout<<"elapsed_seconds="<<maxima[0]<<"\n";
    }

    if(diagnostic) {
        std::size_t vegetation=0,burning=0,burned=0,nonburnable=0;
        for(Cell c:host_result){if(c==Cell::Vegetation)++vegetation;else if(c==Cell::Burning)++burning;else if(c==Cell::Burned)++burned;else ++nonburnable;}
        std::cout<<"rank="<<rank<<" final_counts vegetation="<<vegetation<<" burning="<<burning<<" burned="<<burned<<" nonburnable="<<nonburnable<<"\n"
                 <<"rank="<<rank<<" communication_bytes="<<communication_bytes<<"\n"
                 <<"rank="<<rank<<" initialization_seconds="<<initialization<<" distributed_update_loop_seconds="<<distributed<<" compute_seconds="<<compute_seconds<<" halo_staging_seconds="<<staging_seconds<<" mpi_exchange_seconds="<<exchange_seconds<<" final_result_transfer_seconds="<<final_transfer<<"\n";
    }

    if(show_grid && rank==0) {for(std::size_t r=0;r<rows;++r){for(std::size_t c=0;c<columns;++c)std::cout<<symbol(gathered[r*columns+c]);std::cout<<'\n';}}

    cudaFree(d_current);cudaFree(d_next);
    MPI_Finalize();
    return EXIT_SUCCESS;
}
