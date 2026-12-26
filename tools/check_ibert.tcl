# Bit-error test of all eight QSFP28 lanes with designs/03_qsfp_ibert.
# Usage: vivado -nojournal -nolog -mode batch -source tools/check_ibert.tcl \
#        -tclargs <target> <ibert_qsfp.ltx> [near|cable] [seconds]
#
#   near   (default) each transceiver loops back behind its own serial driver. Needs nothing
#          plugged in; proves the transceivers, their clocks and PLLs, not the cage or a cable.
#   cable  a cable joins the two cages: lane n of one cage is checked against lane n of the other.
#
# The BER printed is the bound that zero errors allow, 1 / bits received, not a measured rate.
if {$argc < 2} { puts "usage: -tclargs <target> <ibert_qsfp.ltx> \[near|cable\] \[seconds\]"; exit 2 }
set mode [expr {$argc > 2 ? [lindex $argv 2] : "near"}]
set seconds [expr {$argc > 3 ? [lindex $argv 3] : 20}]
if {$mode ni {near cable}} { puts "mode must be near or cable, not $mode"; exit 2 }

set thermal_pause /tmp/alivu13p-thermal.pause
close [open $thermal_pause w]
rename exit _exit
proc exit {args} { file delete -force $::thermal_pause; _exit {*}$args }

# Vivado pads its counters with zeros, which Tcl would read as octal.
proc number {text} {
    set text [string trimleft [string trim $text] 0]
    return [expr {$text eq "" ? 0 : $text}]
}

proc main {} {
    global argv mode seconds
    open_hw_manager
    connect_hw_server -quiet
    open_hw_target [lindex $argv 0]
    set dev [lindex [get_hw_devices -quiet -filter {PART == xcvu13p}] 0]
    if {$dev eq ""} { error "no xcvu13p on this target" }
    current_hw_device $dev
    set_property PROBES.FILE [file normalize [lindex $argv 1]] $dev
    refresh_hw_device $dev
    set txs [lsort -dictionary [get_hw_sio_txs -quiet]]
    set rxs [lsort -dictionary [get_hw_sio_rxs -quiet]]
    if {[llength $txs] != 8 || [llength $rxs] != 8} { error "expected 8 lanes, found [llength $txs]; is 03_qsfp_ibert loaded?" }

    set links {}
    for {set i 0} {$i < 8} {incr i} {
        set j [expr {$mode eq "cable" ? ($i + 4) % 8 : $i}]
        lappend links [create_hw_sio_link -description "$i->$j" [lindex $txs $i] [lindex $rxs $j]]
    }
    foreach link $links {
        set_property TX_PATTERN "PRBS 31-bit" $link
        set_property RX_PATTERN "PRBS 31-bit" $link
        set_property LOOPBACK [expr {$mode eq "near" ? "Near-End PMA" : "None"}] $link
    }
    commit_hw_sio $links
    after 500
    foreach value {1 0} {
        foreach link $links {
            set_property LOGIC.TX_RESET_DATAPATH $value $link
        }
        commit_hw_sio $links
    }
    after 200
    foreach value {1 0} {
        foreach link $links { set_property LOGIC.RX_RESET_DATAPATH $value $link }
        commit_hw_sio $links
    }
    after 1000
    foreach value {1 0} {
        foreach link $links { set_property LOGIC.MGT_ERRCNT_RESET_CTRL $value $link }
        commit_hw_sio $links
    }
    after [expr {$seconds * 1000}]
    refresh_hw_sio $links

    set bad 0
    foreach link $links tx $txs {
        set bits [number [get_property RX_RECEIVED_BIT_COUNT $link]]
        set errors [number [get_property LOGIC.ERRBIT_COUNT $link]]
        set status [get_property STATUS $link]
        # Lanes 0-3 are quad 229, cage 0; 4-7 are quad 233, cage 1.
        puts [format "LINK %-6s %-14s %-16s bits=%s errors=%s BER<%.1e" [get_property DESCRIPTION $link] \
            [lindex [split $tx /] end-1] $status $bits $errors [expr {$bits ? 1.0 / $bits : 1.0}]]
        if {!$bits || $errors || [string match -nocase "*no link*" $status]} { set bad 1 }
    }
    close_hw_target
    if {$bad} { error "not every lane is free of errors ($mode)" }
    puts "PASS: 8 lanes, PRBS-31, no bit errors in $seconds s ($mode)"
}
if {[catch {main} message]} { puts "FAIL: $message"; exit 1 }
exit 0
