cmake_minimum_required(VERSION 3.16)
project(Wildfire LANGUAGES CXX)

add_executable(wildfire wildfire.cpp)
set_target_properties(wildfire PROPERTIES
    CXX_STANDARD 17
    CXX_STANDARD_REQUIRED YES
    CXX_EXTENSIONS NO
)
