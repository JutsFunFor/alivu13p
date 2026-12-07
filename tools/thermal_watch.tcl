# Keep the FPGA's die temperature in check, over JTAG, whatever design is loaded.
#
#   vivado -nojournal -nolog -mode batch -source tools/thermal_watch.tcl \
#          -tclargs <jtag-target> <log.csv> <cooldown-script>
#
# The ALIVU13P is a passively cooled datacenter card: it depends on the case airflow, and
# nothing on the board throttles it. The XCVU13P's rated maximum junction temperature is
# 100 C. Three layers, from soft to hard:
#
#   75 C   warning in the log (and the journal, when run as a service)
#   82 C   <cooldown-script> runs once: it unloads the drivers, removes the PCIe endpoint and
#          loads a low-power design; re-armed when the die is back under 72 C
#   85 C   the SYSMON's own over-temperature shutdown, in silicon: it deconfigures the FPGA
#          even if this script, the host or the cable is dead (owner's limit, 2026-12-01)
#
# The 85 C threshold lives in SYSMON registers that every reconfiguration resets to the
# silicon default (125 C), so it is checked on every poll and written again when lost.
#
# Polls every 20 s. The JTAG target is closed between polls, and a poll is skipped while
# /tmp/alivu13p-thermal.pause exists, so programming the device from another Vivado is not
# disturbed: create that file before programming, delete it after.
#
# Vivado's hardware manager leaks memory on every poll (2026-12-07: 60 GB RSS after 30 h, ~11 MB
# a poll), so the script exits after ALIVU13P_THERMAL_RECYCLE_S seconds (default 1800) and the
# service (Restart=always) starts a fresh Vivado; the unit also caps the memory (MemoryMax) as a
# backstop. The cooldown's disarmed state survives the restart in /tmp/alivu13p-thermal.disarmed,
# so a die still above the re-arm level does not run the cooldown again after a recycle. The
# silicon shutdown at 85 C does not depend on this process.

if {$argc < 3} { puts "usage: -tclargs <jtag-target> <log.csv> <cooldown-script>"; exit 2 }
set target   [lindex $argv 0]
set logfile  [lindex $argv 1]
set cooldown [lindex $argv 2]
set pause    /tmp/alivu13p-thermal.pause
set warn_c 75.0
set act_c  82.0
set rearm_c 72.0
set ot_c   85
set ot_lower_c 72
set disarmed /tmp/alivu13p-thermal.disarmed
set recycle_s 1800
if {[info exists ::env(ALIVU13P_THERMAL_RECYCLE_S)]} { set recycle_s $::env(ALIVU13P_THERMAL_RECYCLE_S) }
set t_end [expr {[clock seconds] + $recycle_s}]

proc stamp {} { clock format [clock seconds] -format "%Y-%m-%dT%H:%M:%S" }
proc say {msg} { puts "[stamp] $msg"; flush stdout }

file mkdir [file dirname $logfile]
if {![file exists $logfile]} {
    set f [open $logfile w]; puts $f "time,temp_c,max_c,vccint,ot_shutdown_c,event"; close $f
}

open_hw_manager
connect_hw_server -quiet
set armed [expr {![file exists $disarmed]}]
say "watching $target: warn $warn_c C, cooldown $act_c C, silicon shutdown $ot_c C; log $logfile"

while 1 {
    if {[clock seconds] >= $t_end} { say "recycling Vivado after $recycle_s s (hardware-manager memory leak)"; exit 0 }
    if {[file exists $pause]} { after 20000; continue }
    set event ""
    if {[catch {
        open_hw_target -quiet $target
        set dev [lindex [get_hw_devices -quiet xcvu13p_*] 0]
        if {$dev eq ""} { error "no xcvu13p on $target" }
        refresh_hw_device -quiet -update_hw_probes false $dev
        set s [lindex [get_hw_sysmons] 0]
        refresh_hw_sysmon $s
        if {[get_property OT_AUTOMATIC_SHUTDOWN $s] ne "0011" || abs([get_property ALARM_OT_UPPER $s] - $ot_c) > 1.0} {
            set_property ALARM_OT_UPPER $ot_c $s
            set_property ALARM_OT_LOWER $ot_lower_c $s
            set_property OT_AUTOMATIC_SHUTDOWN 0011 $s
            commit_hw_sysmon $s
            refresh_hw_sysmon $s
            set event "ot-threshold-set"
        }
        set t   [get_property TEMPERATURE $s]
        set mx  [get_property MAX_TEMPERATURE $s]
        set vcc [get_property VCCINT $s]
        set ot  [get_property ALARM_OT_UPPER $s]
        close_hw_target
    } err]} {
        catch {close_hw_target}
        # A device reprogrammed by another Vivado leaves this session's view of the target
        # empty until it reconnects to the hw_server.
        catch {disconnect_hw_server}
        catch {connect_hw_server -quiet}
        say "poll failed: [string trim [lindex [split $err \n] 0]]"
        after 20000
        continue
    }
    if {$t >= $act_c && $armed} {
        set armed 0
        close [open $disarmed w]
        set event "cooldown"
        say "CRITICAL: FPGA at $t C >= $act_c C -- running $cooldown"
        file mkdir [file dirname $pause]; close [open $pause w]
        if {[catch {exec $cooldown 2>@1} out]} { say "cooldown script failed: $out" } else { say $out }
        file delete $pause
    } elseif {$t >= $warn_c} {
        if {$event eq ""} { set event "warning" }
        say "WARNING: FPGA at $t C (>= $warn_c C)"
    } elseif {$t < $rearm_c && !$armed} {
        set armed 1
        file delete $disarmed
        set event "rearmed"
        say "FPGA back at $t C; cooldown re-armed"
    }
    set f [open $logfile a]; puts $f "[stamp],$t,$mx,$vcc,$ot,$event"; close $f
    after 20000
}
