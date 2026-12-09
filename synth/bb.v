(* blackbox *) module memory #(parameter PROGRAM_FILE = "") (input [7:0] addr, output [15:0] instr, input [7:0] addr2, output [15:0] instr2);
endmodule
(* blackbox *) module data_mem (input clk, input rst, input we, input [7:0] waddr, input [7:0] wdata, input [7:0] raddr, output [7:0] rdata, input [7:0] io_in, output [7:0] io_out);
endmodule
