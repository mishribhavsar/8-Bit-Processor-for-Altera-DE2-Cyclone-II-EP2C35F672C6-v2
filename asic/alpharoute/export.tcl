# writes grid.txt, pins.txt and slack.txt from pre_route.odb
set P $::env(PDK)/libs.ref/sky130_fd_sc_hd
set T $::env(CLK_NS)
proc libs {} { global P
  define_corners tt ss ff
  read_liberty -corner tt $P/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
  read_liberty -corner ss $P/lib/sky130_fd_sc_hd__ss_100C_1v60.lib
  read_liberty -corner ff $P/lib/sky130_fd_sc_hd__ff_n40C_1v95.lib }
proc cons {} { global T
  create_clock -name clk -period $T [get_ports clk]
  set_clock_uncertainty -setup 0.25 [get_clocks clk]
  set_clock_uncertainty -hold 0.10 [get_clocks clk]
  set_input_delay [expr 0.2*$T] -clock clk [get_ports {rst en io_in*}]
  set_output_delay [expr 0.2*$T] -clock clk [all_outputs]
  set_load 0.033 [all_outputs]
  set_propagated_clock [all_clocks] }

libs
read_db $::env(IN)
cons
set_wire_rc -signal -layer met2
set_wire_rc -clock -layer met3
estimate_parasitics -placement
set b [ord::get_db_block]; set g [$b getGCellGrid]; set tech [ord::get_db_tech]
set f [open $::env(OUT)/grid.txt w]
set X [$g getGridX]; set Y [$g getGridY]
puts $f "X $X"; puts $f "Y $Y"; set d [$b getDieArea]; puts $f "DIE [$d xMax] [$d yMax]"
foreach n {met1 met2 met3 met4 met5} m {Horizontal Vertical Horizontal Vertical Horizontal} {
  set l [$tech findLayer $n]
  for {set y 0} {$y<[llength $Y]} {incr y} { set r {}
    for {set x 0} {$x<[llength $X]} {incr x} { lappend r [$g get${m}Capacity $l $x $y]/[$g get${m}Usage $l $x $y] }
    puts $f "$n $y $r" } }
close $f
set f [open $::env(OUT)/pins.txt w]
foreach n [$b getNets] {
  puts $f "NET [$n getSigType] [$n getName]"
  foreach t [$n getITerms] {
    set i [$t getInst]; set mt [$t getMTerm]; lassign [$i getOrigin] ox oy
    set s {}
    foreach mp [$mt getMPins] { foreach bx [$mp getGeometry] {
      set ly [$bx getTechLayer]; if {$ly eq "NULL"} continue
      lappend s "[$ly getName]:[$bx xMin]:[$bx yMin]:[$bx xMax]:[$bx yMax]" } }
    puts $f "I [$mt getIoType] [$i getName] [$mt getName] [[$i getMaster] getName] $ox $oy [$i getOrient] $s" }
  foreach t [$n getBTerms] { set s {}
    foreach bp [$t getBPins] { foreach bx [$bp getBoxes] { lappend s "[[$bx getTechLayer] getName]:[$bx xMin]:[$bx yMin]:[$bx xMax]:[$bx yMax]" } }
    puts $f "B [$t getIoType] [$t getName] - - 0 0 R0 $s" } }
close $f
set f [open $::env(OUT)/slack.txt w]
foreach p [get_pins *] { puts $f "[get_full_name $p] [get_property $p max_rise_slack] [get_property $p max_fall_slack]" }
foreach p [get_ports *] { puts $f "[get_full_name $p] [get_property $p max_rise_slack] [get_property $p max_fall_slack]" }
close $f
foreach c {tt ss ff} { puts "corner $c"; report_checks -corner $c -path_delay max -format end; report_checks -corner $c -path_delay min -format end }
report_tns; report_wns
