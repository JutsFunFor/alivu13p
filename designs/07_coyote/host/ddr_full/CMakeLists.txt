# Full card-memory test for Coyote on the ALIVU13P: every DDR4 address the driver can hand out.
#   cmake -S . -B build -DCYT_DIR=<coyote-root> && cmake --build build
cmake_minimum_required(VERSION 3.16)
project(alivu13p_ddr_full CXX)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()
set(CYT_DIR "" CACHE PATH "Coyote repository root")
if(NOT CYT_DIR)
    message(FATAL_ERROR "set -DCYT_DIR=<coyote-root>")
endif()
add_subdirectory(${CYT_DIR}/sw ${CMAKE_BINARY_DIR}/coyote)
add_executable(ddr_full ddr_full.cpp)
target_link_libraries(ddr_full PUBLIC Coyote)
