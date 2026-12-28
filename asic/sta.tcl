set P $::env(PDK)/libs.ref/sky130_fd_sc_hd
set T $::env(CLK_NS)
define_corners tt ss ff
read_liberty -corner tt $P/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
read_liberty -corner ss $P/lib/sky130_fd_sc_hd__ss_100C_1v60.lib
read_liberty -corner ff $P/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib
read_db out/final.odb
define_process_corner -ext_model_index 0 X
extract_parasitics -ext_model_file $::env(PDK)/libs.tech/openlane/rules.openrcx.sky130A.nom.calibre
write_spef out/final.spef
create_clock -name clk -period $T [get_ports clk]
set_clock_uncertainty -setup 0.25 [get_clocks clk]
set_clock_uncertainty -hold 0.10 [get_clocks clk]
set_input_delay [expr 0.2*$T] -clock clk [get_ports {rst en io_in*}]
set_output_delay [expr 0.2*$T] -clock clk [all_outputs]
set_load 0.033 [all_outputs]
set_propagated_clock [all_clocks]
foreach c {tt ss ff} { read_spef -corner $c out/final.spef }
foreach c {tt ss ff} {
  puts "=== corner $c"
  report_checks -corner $c -path_delay max -format end
  report_checks -corner $c -path_delay min -format end
}
puts "=== worst path ss"
report_checks -corner ss -path_delay max -format full
report_tns
report_check_types -max_slew -max_cap -violators
report_power -corner tt
report_design_area
