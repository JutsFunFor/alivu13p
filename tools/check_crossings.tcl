# Which paths are late, which of them cross from one die to another, and are the clock crossings safe?
#
#   vivado -nojournal -nolog -mode batch -source tools/check_crossings.tcl -tclargs <placed or routed .dcp> [cdc report]
#
# Run it after placement: a late path between dies does not get better in the router. Ends with FAIL (exit code 1) if
# a path is late, a die crossing has logic in it and little time left, or a synchroniser seems to be missing.
if {$argc < 1} { puts "usage: -tclargs <checkpoint.dcp> \[cdc report\]"; exit 2 }
set_param general.maxThreads 4
open_checkpoint [lindex $argv 0]

proc short {pin} { regsub -all {\d+} $pin {#} pin; return [string range $pin end-69 end] }
proc table {paths title} {
    set groups [dict create]
    foreach p $paths {
        set key "[short [get_property STARTPOINT_PIN $p]] -> [short [get_property ENDPOINT_PIN $p]]"
        set slack [get_property SLACK $p]
        if {![dict exists $groups $key]} { dict set groups $key [list 0 $slack [get_property SLR_CROSSINGS $p] [get_property LOGIC_LEVELS $p] [get_property DATAPATH_NET_DELAY $p]] }
        lassign [dict get $groups $key] n worst dies levels net
        dict set groups $key [list [expr {$n + 1}] [expr {min($worst, $slack)}] $dies $levels $net]
    }
    puts "\n$title: [llength $paths] paths in [dict size $groups] groups"
    set rows {}
    dict for {key v} $groups { lappend rows [linsert $v end $key] }
    foreach r [lrange [lsort -real -index 1 $rows] 0 14] {
        lassign $r n worst dies levels net key
        puts [format "%5d  slack %6.2f  die crossings %s  logic levels %s  wire %s ns  %s" $n $worst [expr {$dies eq "" ? 0 : $dies}] $levels $net $key]
    }
}

set late [get_timing_paths -quiet -max_paths 5000 -nworst 1 -slack_lesser_than 0]
set tight [get_timing_paths -quiet -max_paths 5000 -nworst 1 -slack_lesser_than 0.3]
set risky {}
foreach p $tight {
    set dies [get_property SLR_CROSSINGS $p]
    if {$dies ne "" && $dies > 0 && [get_property LOGIC_LEVELS $p] > 0} { lappend risky $p }
}
table $late "LATE"
table $risky "DIE CROSSINGS WITH LOGIC AND LESS THAN 0.3 ns LEFT"

# before routing, paths inside one clock are at most some tenths too early; far more means two clocks that have nothing to do
# with each other, and a synchroniser or its constraint is missing
set early [get_timing_paths -quiet -delay_type min -max_paths 2000 -nworst 1 -slack_lesser_than -1.0]
table $early "MORE THAN 1 ns TOO EARLY: IS A SYNCHRONISER MISSING?"

puts "\nPBLOCKS"
foreach b [get_pblocks -quiet] {
    set cells [llength [get_cells -quiet -of_objects $b]]
    puts "  $b: $cells cells, [get_property GRID_RANGES $b][expr {$cells ? {} : { <- EMPTY: is a name in the .xdc wrong?}}]"
}
if {![llength [get_pblocks -quiet]]} { puts "  none: nothing keeps a block in the die of its pins" }

set report [expr {$argc > 1 ? [lindex $argv 1] : "[file rootname [lindex $argv 0]]_cdc.rpt"}]
report_cdc -severity Critical -details -file $report
set f [open $report]; set critical 0
foreach {- n} [regexp -all -inline -line {^CDC-\d+\s+Critical\s+(\d+)\s} [read $f]] { incr critical $n }
close $f
puts "\nCLOCK CROSSINGS: $critical critical entries, see $report"
set bad [expr {[llength $late] + [llength $risky] + [llength $early]}]
puts [expr {$bad ? "FAIL: [llength $late] late paths, [llength $risky] risky die crossings, [llength $early] paths between unrelated clocks" : "PASS: no late path, no risky die crossing; now read the critical clock crossings"}]
exit [expr {$bad ? 1 : 0}]
