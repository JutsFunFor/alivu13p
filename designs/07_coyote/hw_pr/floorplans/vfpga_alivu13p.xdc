# vFPGA (reconfigurable partition inst_user_wrapper_0) on the ALIVU13P, inside the shell pblock and clear of:
#   - the static layer (XDMA), clock regions X5-X7 / Y4-Y7 (SLR1)
#   - the DDR4 controllers: PHYs in column X4 (c2: X4Y9-Y11, c3: X4Y12-Y14), c2's fabric logic in X2-X3 / Y8-Y10
#   - SLR1, 88 % full with the shell's dynamic layer
# Shape: a U around the X4 PHY column, in SLR2 + SLR3:
#   right  X5-X7 / Y9-Y15        224 URAM, 336 RAMB36
#   left   X0-X3 / Y11-Y15       160 URAM, 480 RAMB36 (incl. the SLR2-SLR3 Laguna columns)
#   joint  X4Y15 logic only       16 URAM,  24 RAMB36 (its 52 IOB sites are unbonded and left out)
# Total about 400 URAM288, 840 RAMB36, 73 k slices (585 k LUT). Measured 2026-11-30 on the routed flash image.
create_pblock pblock_inst_user_wrapper_0
add_cells_to_pblock [get_pblocks pblock_inst_user_wrapper_0] [get_cells -quiet [list inst_shell/inst_dynamic/inst_user_wrapper_0]]
resize_pblock [get_pblocks pblock_inst_user_wrapper_0] -add {CLOCKREGION_X5Y9:CLOCKREGION_X7Y15}
resize_pblock [get_pblocks pblock_inst_user_wrapper_0] -add {CLOCKREGION_X0Y11:CLOCKREGION_X3Y15}
resize_pblock [get_pblocks pblock_inst_user_wrapper_0] -add {SLICE_X117Y900:SLICE_X145Y959 RAMB18_X8Y360:RAMB18_X9Y383 RAMB36_X8Y180:RAMB36_X9Y191 URAM288_X2Y240:URAM288_X2Y255 DSP48E2_X16Y360:DSP48E2_X19Y383}
set_property SNAPPING_MODE ON [get_pblocks pblock_inst_user_wrapper_0]
set_property IS_SOFT FALSE [get_pblocks pblock_inst_user_wrapper_0]
