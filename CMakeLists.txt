cmake_minimum_required(VERSION 3.16)
project(Wildfire LANGUAGES CXX)

function(add_wildfire_executable target)
    add_executable(${target} wildfire.cpp)
    set_target_properties(${target} PROPERTIES
        CXX_STANDARD 17
        CXX_STANDARD_REQUIRED YES
        CXX_EXTENSIONS NO
    )
endfunction()

add_wildfire_executable(wildfire)

find_package(OpenMP REQUIRED COMPONENTS CXX)
add_wildfire_executable(wildfire_omp)
target_compile_definitions(wildfire_omp PRIVATE WILDFIRE_USE_OPENMP=1)
target_link_libraries(wildfire_omp PRIVATE OpenMP::OpenMP_CXX)
