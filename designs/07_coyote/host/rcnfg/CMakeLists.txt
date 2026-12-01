# rcnfg: runtime shell / vFPGA reconfiguration of the ALIVU13P Coyote card over PCIe.
#   cmake -S . -B build -DCYT_DIR=<coyote-root> && cmake --build build
cmake_minimum_required(VERSION 3.16)
project(alivu13p_rcnfg CXX)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()
set(CYT_DIR "" CACHE PATH "Coyote repository root")
if(NOT CYT_DIR)
    message(FATAL_ERROR "set -DCYT_DIR=<coyote-root>")
endif()
add_subdirectory(${CYT_DIR}/sw ${CMAKE_BINARY_DIR}/coyote)
add_executable(rcnfg rcnfg.cpp)
target_link_libraries(rcnfg PUBLIC Coyote)
