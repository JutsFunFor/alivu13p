# Write a bitstream into the configuration flash, so the FPGA configures itself at power-on.
#
#   vivado -nojournal -nolog -mode batch -source tools/flash_program.tcl \
#          -tclargs <jtag-target> <design.bit> [boot]
#
# The flash is a Micron MT25QU02G (2 Gb, 1.8 V, SPI x4). That part name comes from the
# board's upstream bring-up scripts; Vivado reads the flash's JEDEC ID before it erases
# anything and refuses to continue on a mismatch, so a wrong guess cannot write a wrong
# part -- the ID check is the verification.
#
# The bitstream must carry the SPI configuration settings of xdc/bitstream.xdc (SPIx4,
# 32-bit addressing): those are what the FPGA follows when it reads itself back out.
#
# Programming the flash loads Vivado's indirect-programming core into the FPGA, so the
# running design -- and with it the PCIe endpoint -- is gone for the duration. Unload the
# driver and remove the endpoint first (host/pcie_bringup.sh detach).
#
# With "boot" as the third argument the FPGA is told to reconfigure from the flash once
# writing is done (JPROGRAM), which proves the image boots without a power cycle. The PCIe
# endpoint then needs a rescan or a warm reboot to reappear, exactly as after JTAG.

if {$argc < 2} {
    puts "usage: -tclargs <jtag-target> <design.bit> \[boot\]"
    exit 2
}
set target  [lindex $argv 0]
set bitfile [file normalize [lindex $argv 1]]
set boot    [expr {$argc > 2 && [lindex $argv 2] eq "boot"}]
set part    mt25qu02g-spi-x1_x2_x4

if {![file exists $bitfile]} { puts "no such bitstream: $bitfile"; exit 2 }

source [file join [file dirname [file normalize [info script]]] pcie_guard.tcl]
require_pcie_detached

# Bitstream -> flash image. 256 MB is the whole device; the image starts at 0, where the
# FPGA's configuration logic looks first.
set mcs [file rootname $bitfile].mcs
write_cfgmem -force -format mcs -size 256 -interface SPIx4 -loadbit "up 0x00000000 $bitfile" -file $mcs
puts "flash image: $mcs"

# Pause tools/thermal_watch.tcl while this script holds the JTAG target; removed on any exit.
set thermal_pause /tmp/alivu13p-thermal.pause
close [open $thermal_pause w]
rename exit _exit
proc exit {args} { file delete -force $::thermal_pause; _exit {*}$args }

open_hw_manager
connect_hw_server -quiet
open_hw_target $target
set dev [lindex [get_hw_devices xcvu13p_*] 0]
if {$dev eq ""} { puts "no xcvu13p on $target"; exit 1 }
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

set cfgmem [create_hw_cfgmem -hw_device $dev [lindex [get_cfgmem_parts $part] 0]]
set_property PROGRAM.FILES             [list $mcs] $cfgmem
set_property PROGRAM.ADDRESS_RANGE     {use_file} $cfgmem
set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $cfgmem
set_property PROGRAM.BLANK_CHECK       0 $cfgmem
set_property PROGRAM.ERASE             1 $cfgmem
set_property PROGRAM.CFG_PROGRAM       1 $cfgmem
set_property PROGRAM.VERIFY            1 $cfgmem
set_property PROGRAM.CHECKSUM          0 $cfgmem

# The indirect-programming core that bridges JTAG to the flash pins.
create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
program_hw_devices $dev
refresh_hw_device -update_hw_probes false $dev

if {[catch {program_hw_cfgmem -hw_cfgmem $cfgmem} err]} {
    puts "FLASH PROGRAMMING FAILED: $err"
    exit 1
}
puts "FLASH PROGRAMMED AND VERIFIED: $part <- [file tail $bitfile]"

if {$boot} {
    boot_hw_device $dev
    after 15000
    refresh_hw_device -update_hw_probes false $dev
    set done 1
    foreach p [list_property $dev] {
        if {[string match {REGISTER.CONFIG_STATUS.SLR*.BIT\[14\]_DONE_PIN} $p] && [get_property -quiet $p $dev] ne "1"} { set done 0 }
    }
    puts "BOOTED FROM FLASH: DONE = $done"
    if {!$done} { exit 1 }
}
close_hw_target
exit 0
