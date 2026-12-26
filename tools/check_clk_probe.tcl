# Read the twelve frequency counters of designs/00_clk_probe and judge them.
# Usage: vivado -nojournal -nolog -mode batch -source tools/check_clk_probe.tcl \
#        -tclargs <target> <clk_probe.ltx>
#
# Each counter is gated for one second, so its value is a frequency in Hz. Four probes are
# controls with a known answer (two oscillators, two pins with nothing behind them). If a
# control is wrong the measurement is broken, and nothing else here means anything.
if {$argc != 2} { puts "usage: -tclargs <target> <clk_probe.ltx>"; exit 2 }

# index {pin expectation in MHz, "dead", or "-" for no claim}
set expected {
    0  {AW9  -}      1  {AV11 100.0}   2 {AT11 -}      3  {AP11 -}
    4  {AM11 -}      5  {AK11 100.0}   6 {AH11 -}      7  {AF11 -}
    8  {Y11  161.1328} 9  {V11  dead}   10 {D11  161.1328} 11 {B11  dead}
}

# Keep tools/thermal_watch.tcl off the cable while this script holds it.
set thermal_pause /tmp/alivu13p-thermal.pause
close [open $thermal_pause w]
rename exit _exit
proc exit {args} { file delete -force $::thermal_pause; _exit {*}$args }

proc main {} {
    global argv expected
    set ltx [file normalize [lindex $argv 1]]
    if {![file isfile $ltx]} { error "missing probes file: $ltx" }
    open_hw_manager
    connect_hw_server -quiet
    open_hw_target [lindex $argv 0]
    set dev [lindex [get_hw_devices -quiet -filter {PART == xcvu13p}] 0]
    if {$dev eq ""} { error "no xcvu13p on this target" }
    current_hw_device $dev
    set_property PROBES.FILE $ltx $dev
    refresh_hw_device $dev
    set vio [lindex [get_hw_vios -quiet -of_objects $dev] 0]
    if {$vio eq ""} { error "the design has no VIO; is 00_clk_probe loaded?" }

    # Two gates, so that the values come from a whole second after the device started.
    after 2500
    refresh_hw_vio $vio
    set bad 0
    dict for {index pair} $expected {
        lassign $pair pin want
        set p [get_hw_probes -quiet -of_objects $vio -filter "NAME == count\[$index\]"]
        if {[llength $p] != 1} { error "missing probe count\[$index\]" }
        scan [get_property INPUT_VALUE $p] %x hz
        set mhz [expr {$hz / 1e6}]
        set verdict "no claim"
        if {$want eq "dead"} {
            set verdict [expr {$hz == 0 ? "ok, dead as expected" : "WRONG, expected dead"}]
        } elseif {$want ne "-"} {
            # 200 ppm covers two crystal oscillators of 100 ppm each.
            set ok [expr {abs($mhz / $want - 1) < 200e-6}]
            set verdict [expr {$ok ? "ok" : "WRONG, expected $want MHz"}]
        }
        if {[string match WRONG* $verdict]} { set bad 1 }
        puts [format "PROBE %2d %-4s %11.6f MHz  %s" $index $pin $mhz $verdict]
    }
    close_hw_target
    if {$bad} { error "a clock with a known answer is wrong" }
    puts "PASS: both PCIe references, both QSFP references and both dead controls read as expected"
}
if {[catch {main} message]} { puts "FAIL: $message"; exit 1 }
exit 0
