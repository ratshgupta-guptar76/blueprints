current_design $::env(DESIGN_NAME)
set_units -time ns

set clock_port __VIRTUAL_CLK__
if { [info exists ::env(CLOCK_PORT)] } {
    set port_count [llength $::env(CLOCK_PORT)]
    if { $port_count > "0" } {
        set ::clock_port [lindex $::env(CLOCK_PORT) 0]
    }
}

set port_args [get_ports $clock_port]

puts "\[INFO] Using clock $clock_port…"
create_clock {*}$port_args -name $clock_port -period $::env(CLOCK_PERIOD)

set input_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]
set output_delay_value [expr $::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100]

set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
if { [info exists ::env(MAX_TRANSITION_CONSTRAINT)] } {
    set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design]
}
if { [info exists ::env(MAX_CAPACITANCE_CONSTRAINT)] } {
    set_max_capacitance $::env(MAX_CAPACITANCE_CONSTRAINT) [current_design]
}

set clocks [get_clocks $clock_port]

# Direct Core Signal Ports
# A07_dcim_top's data pins (see src/A07_dcim_top.sv): the *_PU/_PD/_CS/_SL/_IE/_OE/
# _PDRV0/_PDRV1 pad-config ports and the unused y_bit_IN/done_IN/busy_IN
# receiver ports are tied to constants in RTL and left unconstrained here,
# same as any other tie-off pin.
set core_bidir_in_ports [get_ports {
    a_bit
    w_bit
    start
    cont
    P_minus1[2:0]
}]

set core_bidir_out_ports [get_ports {
    y_bit_OUT
    done_OUT
    busy_OUT
}]

set_input_delay -min 0 -clock $clocks $core_bidir_in_ports
set_input_delay -max $input_delay_value -clock $clocks $core_bidir_in_ports
set_output_delay $output_delay_value -clock $clocks $core_bidir_out_ports

set core_input_ports [get_ports {
    rst_n
    a_bit
    w_bit
    start
    cont
    P_minus1[2:0]
}]

set_input_delay -min 0 -clock $clocks $core_input_ports
set_input_delay -max $input_delay_value -clock $clocks $core_input_ports

set cap_load [expr $::env(OUTPUT_CAP_LOAD) / 1000.0]
set_load $cap_load [all_outputs]

set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) $clocks
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) $clocks

set_timing_derate -early [expr 1-[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]
set_timing_derate -late [expr 1+[expr $::env(TIME_DERATING_CONSTRAINT) / 100]]

if { [info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS) } {
    unset_propagated_clock [all_clocks]
} else {
    set_propagated_clock [all_clocks]
}

# SRAM write-port timing budget
# Requirement (measured with ngspice on the extracted array, see
# ip/sram_32x8_9T/lib/write_checks.py): WBL/WBLB must be stable 1.5 ns before WL
# falls and must not change until 0.25 ns after it.
#
# src/sram_write_port.sv launches WBL/WBLB (wr_data) and the row address only from
# the RISING clock edge and the word-line enable only from the FALLING edge, so the
# two sets of edges are half a period apart. If every bitline/address path and every
# word-line path settles within SRAM_WR_BUDGET after its own launching edge, any
# bitline change and any WL edge are at least (CLOCK_PERIOD/2 - 2*SRAM_WR_BUDGET)
# apart on both sides, which must cover the 1.5 ns setup and 0.25 ns hold above:
# 20 - 2*8 = 4 ns at 25 MHz.
#
# Why a budget: set_data_check resolves edge pairing unreliably when the data and
# the reference launch from opposite clock edges (it paired the 40 ns bitline launch
# with the 20 ns WL fall and reported -21.6 ns). The Liberty setup_falling/hold_falling
# arcs on WL are not evaluated as checks either, because WL is not a clock pin; OpenSTA
# does subtract the 1.5 ns Liberty setup at WBL/WBLB once they are max-delay endpoints,
# so their effective budget is 6.5 ns (stricter, still safe).
#
# Assumptions STA does not check (verified elsewhere):
#  - Edge discipline: WL enable from the falling edge only, wr_data/wr_addr from the
#    rising edge only. If WL were launched from the same edge as the bitlines again,
#    these limits would not catch the race. Checked per netlist by the SDC audit
#    (every WL reached by the negedge enable flop, every WBL/WBLB path rising-edge).
#  - w_en is a 1-cycle pulse with idle cycles between requests (one per COLS shifts),
#    so wr_addr/wr_data never change while wr_en is high. Guaranteed by weight_load /
#    control_fsm, checked by the sram_write_port and core cocotb tests.
#  - Clock duty cycle: the budget needs each phase >= budget + requirement (9.5 ns,
#    i.e. 24-76 % duty at 25 MHz); the measured delays (<= 4 ns) tolerate about 5-95 %.
#
# Uses the per-bitcell pins when the hierarchical SRAM netlist is linked
# (STA_MACRO_PRIORITIZE_NL) and the macro pins otherwise.
#
# Expected warning: OpenSTA prints "[STA-1551] ... WL[n] is not a valid endpoint" for
# every WL pin. WL is the related pin of the Liberty write checks, so it has timing
# fanout and is not a natural endpoint; OpenSTA still applies the max_delay there as
# an "internal path endpoint" (all WL pins appear in the path delay group of the
# reports). Harmless; any OTHER warning on the set_max_delay line is not.
set sram_wr_budget 8.0
if { [expr {$::env(CLOCK_PERIOD) / 2.0 - 2 * $sram_wr_budget}] < 1.5 } {
    puts "\[WARNING] SRAM write budget leaves less than 1.5 ns at CLOCK_PERIOD=$::env(CLOCK_PERIOD); revisit sram_wr_budget."
}
set sram_wr_pins 0
foreach sram_cell [get_cells -quiet {*u_sram_32x8_9T_*}] {
    set sram_inst [get_full_name $sram_cell]
    if {[llength [get_pins -quiet "$sram_inst/bit_r0_c0/WL"]] == 1} {
        set wr_pins [get_pins -quiet "$sram_inst/bit_r*_c*/WL $sram_inst/bit_r*_c*/WBL $sram_inst/bit_r*_c*/WBLB"]
    } else {
        set wr_pins [get_pins -quiet "$sram_inst/WL\[*\] $sram_inst/WBL\[*\] $sram_inst/WBLB\[*\]"]
    }
    if {[llength $wr_pins] > 0} {
        set_max_delay $sram_wr_budget -to $wr_pins
        incr sram_wr_pins [llength $wr_pins]
    }
}
puts "\[INFO] SRAM write-port timing budget: ${sram_wr_budget} ns on $sram_wr_pins WL/WBL/WBLB pins"
if { $sram_wr_pins == 0 } {
    puts "\[WARNING] No sram_32x8_9T instances matched; SRAM write-port budget not applied."
}
