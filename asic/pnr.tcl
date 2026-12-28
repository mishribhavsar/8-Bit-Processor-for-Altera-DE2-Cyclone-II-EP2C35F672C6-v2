set P $::env(PDK)/libs.ref/sky130_fd_sc_hd
set T $::env(CLK_NS)
define_corners tt ss ff
read_liberty -corner tt $P/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
read_liberty -corner ss $P/lib/sky130_fd_sc_hd__ss_100C_1v60.lib
read_liberty -corner ff $P/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib
read_lef $P/techlef/sky130_fd_sc_hd__nom.tlef
read_lef $P/lef/sky130_fd_sc_hd.lef
read_lef $P/lef/sky130_ef_sc_hd.lef
read_verilog out/synth.v
link_design processor_pipe
set_dont_use {sky130_fd_sc_hd__probe* sky130_fd_sc_hd__lpflow_* *_0}
create_clock -name clk -period $T [get_ports clk]
set_clock_uncertainty -setup 0.25 [get_clocks clk]
set_clock_uncertainty -hold 0.10 [get_clocks clk]
set_input_delay [expr 0.2*$T] -clock clk [get_ports {rst en io_in*}]
set_output_delay [expr 0.2*$T] -clock clk [all_outputs]
set_load 0.033 [all_outputs]

# floorplan and power
initialize_floorplan -utilization 45 -aspect_ratio 1 -core_space 12 -site unithd
source asic/tracks.tcl
place_pins -hor_layers met3 -ver_layers met2
tapcell -distance 14 -tapcell_master sky130_fd_sc_hd__tapvpwrvgnd_1
add_global_connection -net VPWR -pin_pattern {^VPWR$} -power
add_global_connection -net VPWR -pin_pattern {^VPB$}
add_global_connection -net VGND -pin_pattern {^VGND$} -ground
add_global_connection -net VGND -pin_pattern {^VNB$}
pdn::global_connect [ord::get_db_block]
set_voltage_domain -name CORE -power VPWR -ground VGND
define_pdn_grid -name grid -voltage_domains CORE -pins {met4 met5}
add_pdn_stripe -layer met1 -width 0.48 -followpins
add_pdn_stripe -layer met4 -width 1.6 -pitch 50 -offset 16
add_pdn_stripe -layer met5 -width 1.6 -pitch 50 -offset 16
add_pdn_connect -layers {met1 met4}
add_pdn_connect -layers {met4 met5}
pdngen

# placement
set_wire_rc -signal -layer met2
set_wire_rc -clock -layer met3
set_routing_layers -signal met1-met5 -clock met3-met5
global_placement -density 0.6 -pad_left 1 -pad_right 1
estimate_parasitics -placement
buffer_ports
repair_design -slew_margin 50 -cap_margin 30
repair_tie_fanout -separation 5 sky130_fd_sc_hd__conb_1/HI
repair_tie_fanout -separation 5 sky130_fd_sc_hd__conb_1/LO
detailed_placement

# clock tree
clock_tree_synthesis -root_buf sky130_fd_sc_hd__clkbuf_16 -buf_list {sky130_fd_sc_hd__clkbuf_4 sky130_fd_sc_hd__clkbuf_8} -sink_clustering_enable
set_propagated_clock [all_clocks]
detailed_placement
estimate_parasitics -placement
repair_timing -setup
repair_timing -hold -slack_margin 0.10
# antenna diodes on long nets
set blk [ord::get_db_block]
set dm [[ord::get_db] findMaster sky130_fd_sc_hd__diode_2]
set k 0
foreach n [$blk getNets] {
  if {[$n getSigType] != "SIGNAL"} continue
  set b [$n getTermBBox]
  if {([$b dx] + [$b dy]) < 120000} continue
  set lim [expr [$n getITermCount] <= 5 ? 9 : 2]
  foreach t [$n getITerms] {
    if {[[$t getMTerm] getIoType] != "INPUT"} continue
    set c [$t getInst]; set bb [$c getBBox]
    set d [odb::dbInst_create $blk $dm "ant_$k"]; incr k
    [$d findITerm DIODE] connect $n
    $d setOrient [$c getOrient]; $d setLocation [$bb xMax] [$bb yMin]; $d setPlacementStatus PLACED
    incr lim -1
    if {$lim <= 0} break
  }
}
puts "antenna diodes added $k"
detailed_placement
check_placement -verbose

# routing
global_route -congestion_iterations 50
catch {repair_antennas [lindex [get_lib_pins */sky130_fd_sc_hd__diode_2/DIODE] 0] -iterations 1}
foreach i [[ord::get_db_block] getInsts] {
  if {[string match *diode* [[$i getMaster] getName]]} { $i setPlacementStatus PLACED }
}
detailed_placement
check_placement -verbose
global_route -guide_file out/route.guide -congestion_iterations 50
filler_placement {sky130_ef_sc_hd__decap_12 sky130_fd_sc_hd__decap_8 sky130_fd_sc_hd__decap_6 sky130_fd_sc_hd__decap_4 sky130_fd_sc_hd__decap_3 sky130_fd_sc_hd__fill_2 sky130_fd_sc_hd__fill_1}
pdn::global_connect [ord::get_db_block]
write_db out/pre_route.odb
detailed_route -guide out/route.guide -output_drc out/route_drc.rpt -droute_end_iter 40 -verbose 1
check_antennas -report_file out/antenna.rpt
write_db out/final.odb
write_def out/final.def
write_verilog -include_pwr_gnd -remove_cells {sky130_fd_sc_hd__fill_1 sky130_fd_sc_hd__fill_2 sky130_fd_sc_hd__tapvpwrvgnd_1} out/final_pwr.v
write_verilog out/final.v
report_design_area
