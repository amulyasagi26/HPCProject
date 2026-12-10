cmake_minimum_required(VERSION 3.16)
project(Wildfire LANGUAGES CXX)

option(WILDFIRE_ENABLE_CUDA "Build the single-GPU CUDA executable" OFF)
option(WILDFIRE_ENABLE_MPI_CUDA "Build the optional MPI+CUDA executable" OFF)

function(add_wildfire_executable target)
    add_executable(${target} wildfire.cpp)
    set_target_properties(${target} PROPERTIES
        CXX_STANDARD 17
        CXX_STANDARD_REQUIRED YES
        CXX_EXTENSIONS NO
    )
endfunction()

add_wildfire_executable(wildfire)

# Apple Clang does not search Homebrew's keg-only libomp automatically. Supply
# hints only when that installation is present; HPC compiler environments keep
# using CMake's normal OpenMP discovery.
if(APPLE AND CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    find_path(WILDFIRE_LIBOMP_INCLUDE_DIR omp.h
        HINTS /opt/homebrew/opt/libomp/include /usr/local/opt/libomp/include)
    find_library(WILDFIRE_LIBOMP_LIBRARY omp
        HINTS /opt/homebrew/opt/libomp/lib /usr/local/opt/libomp/lib)
    if(WILDFIRE_LIBOMP_INCLUDE_DIR AND WILDFIRE_LIBOMP_LIBRARY)
        set(OpenMP_CXX_FLAGS "-Xpreprocessor -fopenmp" CACHE STRING "" FORCE)
        set(OpenMP_CXX_LIB_NAMES "omp" CACHE STRING "" FORCE)
        set(OpenMP_omp_LIBRARY "${WILDFIRE_LIBOMP_LIBRARY}" CACHE FILEPATH "" FORCE)
        set(OpenMP_CXX_INCLUDE_DIR "${WILDFIRE_LIBOMP_INCLUDE_DIR}" CACHE PATH "" FORCE)
    endif()
endif()

find_package(OpenMP REQUIRED COMPONENTS CXX)
add_wildfire_executable(wildfire_omp)
target_compile_definitions(wildfire_omp PRIVATE WILDFIRE_USE_OPENMP=1)
target_link_libraries(wildfire_omp PRIVATE OpenMP::OpenMP_CXX)

if(WILDFIRE_ENABLE_CUDA)
    include(CheckLanguage)
    check_language(CUDA)
    if(NOT CMAKE_CUDA_COMPILER)
        message(FATAL_ERROR
            "WILDFIRE_ENABLE_CUDA=ON, but CMake could not find a CUDA compiler")
    endif()
    enable_language(CUDA)
    add_executable(wildfire_cuda wildfire_cuda.cu)
    set_target_properties(wildfire_cuda PROPERTIES
        CUDA_STANDARD 17
        CUDA_STANDARD_REQUIRED YES
        CUDA_EXTENSIONS NO
    )
endif()

if(WILDFIRE_ENABLE_MPI_CUDA)
    if(NOT WILDFIRE_ENABLE_CUDA)
        message(FATAL_ERROR "WILDFIRE_ENABLE_MPI_CUDA=ON requires WILDFIRE_ENABLE_CUDA=ON")
    endif()
    find_package(MPI REQUIRED COMPONENTS CXX)
    include(CheckLanguage)
    check_language(CUDA)
    if(NOT CMAKE_CUDA_COMPILER)
        message(FATAL_ERROR "WILDFIRE_ENABLE_MPI_CUDA=ON, but CMake could not find a CUDA compiler")
    endif()
    enable_language(CUDA)
    add_executable(wildfire_mpi_cuda wildfire_mpi_cuda.cu)
    set_target_properties(wildfire_mpi_cuda PROPERTIES
        CUDA_STANDARD 17
        CUDA_STANDARD_REQUIRED YES
        CUDA_EXTENSIONS NO
    )
    target_link_libraries(wildfire_mpi_cuda PRIVATE MPI::MPI_CXX)
endif()
