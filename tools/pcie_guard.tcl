# Sourced by the scripts that reconfigure the FPGA over JTAG.
#
# Reconfiguring a card whose PCIe endpoint still has a kernel driver bound pulls the device
# out from under a mapped BAR: the next access ends in a machine check that can take the
# host down, not in an error message. So refuse while any endpoint that this repository's
# designs can present has a driver: Xilinx (10ee), or Corundum's network card (1234:1001).
#
# The check reads this machine's sysfs. If the card sits in another machine (a remote
# hw_server), check there, then set ALIVU13P_SKIP_PCIE_GUARD=1.
# ALIVU13P_SYSFS_PCI replaces the sysfs path for tools/tests/test_reprogram_guard.py.

proc pcie_bound_endpoints {} {
    set root /sys/bus/pci/devices
    if {[info exists ::env(ALIVU13P_SYSFS_PCI)]} { set root $::env(ALIVU13P_SYSFS_PCI) }
    set bound {}
    foreach dev [glob -nocomplain -directory $root *] {
        if {[catch {set f [open [file join $dev vendor]]}]} { continue }
        set vendor [string trim [read $f]]
        close $f
        set device ""
        if {![catch {set f [open [file join $dev device]]}]} { set device [string trim [read $f]]; close $f }
        if {$vendor ne "0x10ee" && "$vendor:$device" ne "0x1234:0x1001"} { continue }
        set link [file join $dev driver]
        if {![catch {file readlink $link} driver]} {
            lappend bound "[file tail $dev] ([file tail $driver])"
        }
    }
    return $bound
}

proc require_pcie_detached {} {
    if {[info exists ::env(ALIVU13P_SKIP_PCIE_GUARD)] && $::env(ALIVU13P_SKIP_PCIE_GUARD) eq "1"} { return }
    set bound [pcie_bound_endpoints]
    if {[llength $bound] == 0} { return }
    puts "REFUSED: a kernel driver is still bound to [join $bound {, }]."
    puts "Reconfiguring the FPGA now can crash this machine. Stop whatever uses the card,"
    puts "unload the driver (sudo rmmod coyote_driver, xdma or mqnic), remove the endpoint"
    puts "(echo 1 | sudo tee /sys/bus/pci/devices/<address>/remove) and run this again."
    exit 3
}
