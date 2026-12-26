# Transceivers of all eight ports: 2 sends to itself inside the chip, 0 is normal.
#   vivado -mode batch -source host/loopback.tcl -tclargs <target> <fpga.ltx> <0|2>
lassign $argv target probes mode
if {$mode ni {0 2}} { puts "usage: -tclargs <target> <fpga.ltx> <0|2>"; exit 2 }
open_hw_manager
connect_hw_server -quiet
open_hw_target $target
set device [lindex [get_hw_devices xcvu13p*] 0]
current_hw_device $device
set_property PROBES.FILE $probes $device
set_property FULL_PROBES.FILE $probes $device
refresh_hw_device -quiet $device
set vio [get_hw_vios -of_objects $device]
set out [get_hw_probes -of_objects $vio -filter {TYPE == vio_output}]
set in [get_hw_probes -of_objects $vio -filter {TYPE == vio_input}]
set_property OUTPUT_VALUE_RADIX UNSIGNED $out
set_property OUTPUT_VALUE $mode $out
commit_hw_vio $out
after 3000
refresh_hw_vio $vio
set_property INPUT_VALUE_RADIX BINARY $in
puts "LINK receivers with a signal, port 8 to 1: [get_property INPUT_VALUE $in]"
close_hw_target
exit 0
