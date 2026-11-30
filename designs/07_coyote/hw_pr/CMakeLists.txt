# Coyote shell for the ALIVU13P with application-level partial reconfiguration (EN_PR=1): one vFPGA region whose user
# logic can be rebuilt on its own (app flow, against this shell's locked checkpoint) and loaded at run time without a
# reboot. Same interfaces as the flash image (host stream + card memory, 512 bit at 250 MHz); the first app in the
# region is example 01's loopback (perf_local, SystemVerilog). Floorplan: floorplans/vfpga_alivu13p.xdc.
#
#   cmake <this dir> -DCYT_DIR=<coyote> -DFDEV_NAME=alivu13p -DBUILD_SHELL=1 -DBUILD_STATIC=0 \
#         -DSTATIC_PATH=<dir with static_routed_locked_alivu13p.dcp> -DEN_XTERM=0 -DCOMP_CORES=12
#   make project && make bitgen
cmake_minimum_required(VERSION 3.16)
set(CYT_DIR ${CMAKE_SOURCE_DIR}/../../../third_party/Coyote CACHE PATH "Coyote checkout (designs/07_coyote/setup.sh)")
set(CMAKE_MODULE_PATH ${CMAKE_MODULE_PATH} ${CYT_DIR}/cmake)
find_package(CoyoteHW REQUIRED)
project(alivu13p_pr)
set(EN_STRM 1)
set(EN_MEM 1)
set(N_REGIONS 1)
set(EN_PR 1)
set(N_CONFIG 1)
set(BUILD_OPT 1)
set(FPLAN_PATH "${CMAKE_SOURCE_DIR}/floorplans/vfpga_alivu13p.xdc")
validation_checks_hw()
load_apps(VFPGA_C0_0 "src")
create_hw()
