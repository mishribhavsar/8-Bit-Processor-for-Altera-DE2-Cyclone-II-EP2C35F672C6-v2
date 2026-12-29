read_db $::env(IN)
detailed_route -guide out/route.guide -output_drc out/route_drc.rpt -droute_end_iter 40 -verbose 1
check_antennas -report_file out/antenna.rpt
write_db out/final.odb
write_def out/final.def
write_verilog -include_pwr_gnd -remove_cells {sky130_fd_sc_hd__fill_1 sky130_fd_sc_hd__fill_2 sky130_fd_sc_hd__tapvpwrvgnd_1} out/final_pwr.v
write_verilog out/final.v
report_design_area
