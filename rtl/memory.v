`timescale 1ns/1ps
// Instruction ROM: 256 x 16, loaded from a hex file made by tools/asm.py
// Second read port (addr2) is used by the out-of-order core's 2-wide fetch.
module memory #(
    parameter PROGRAM_FILE = "../mem/program.hex"
) (
    input  [7:0]  addr,
    output [15:0] instr,
    input  [7:0]  addr2,
    output [15:0] instr2
);
    reg [15:0] mem [0:255];

    initial $readmemh(PROGRAM_FILE, mem);

    assign instr  = mem[addr];
    assign instr2 = mem[addr2];
endmodule
