// -----------------------------------------------------------------------------
// tb_trace_ooo.v  --  prints a cycle-by-cycle event trace of the out-of-order
//   core (dispatch / issue / CDB / commit / flush) for a short program run.
//   Usage: iverilog ... -DTRACE_FILE=\"../bench/mul_loop.hex\" tb_trace_ooo.v
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`ifndef TRACE_FILE
  `define TRACE_FILE "../bench/mul_loop.hex"
`endif
module tb_trace_ooo;
    reg clk = 0, rst = 1;
    reg [7:0] io_in = 8'd4;
    wire [7:0] io_out, pc_out, rpc; wire [15:0] rir; wire rv, h, ev, fw, fl, zf, pf, cf, of, af;
    wire [31:0] regs;

    processor_ooo dut (.clk(clk), .rst(rst), .en(1'b1), .io_in(io_in), .io_out(io_out),
        .pc_out(pc_out), .retire_valid(rv), .retire_pc(rpc), .retire_instr(rir),
        .retire_fused(), .retire_instr2(), .halted(h),
        .ex_valid(ev), .dbg_fwd(fw), .dbg_flush(fl),
        .zf(zf), .pf(pf), .cf(cf), .of(of), .af(af), .regs_flat(regs));

    always #5 clk = ~clk;

    integer cyc = 0, k;
    reg [8*40-1:0] col;
    reg [8*10-1:0] c1, c2, c3;
    reg [15:0] rom [0:255];

    initial begin
        $readmemh(`TRACE_FILE, rom);
        for (k = 0; k < 256; k = k + 1) dut.MEM_inst.mem[k] = rom[k];
        @(negedge clk) rst = 0;
        $display("cyc | dispatch (pc:instr ->tag) | issue            | CDB     | commit        | ROB");
        repeat (45) begin
            @(posedge clk); #0;
        end
        $finish;
    end

    always @(negedge clk) if (!rst) begin
        cyc = cyc + 1;
        $write("%3d | ", cyc);
        if (dut.d_fire) $sformat(col, "%h:%h ->t%0d%s", dut.fb_pc, dut.fb_instr, dut.tail, dut.d_fuse ? " fused" : "");
        else            $sformat(col, "%0s", dut.fb_valid ? "(stall)" : "-");
        $write("%-24s | ", col);
        c1 = ""; c2 = ""; c3 = "";
        if (dut.alu_issue) $sformat(c1, "ALU:t%0d ", dut.ra_tag[dut.ra_sel]);
        if (dut.md_issue)  $sformat(c2, "MD:t%0d ",  dut.rm_tag[dut.rm_sel]);
        if (dut.ls_issue)  $sformat(c3, "LS:t%0d",   dut.rl_tag[dut.rl_sel]);
        $sformat(col, "%0s%0s%0s", c1, c2, c3);
        $write("%-16s | ", col);
        if (dut.cdb_v) $sformat(col, "t%0d=%h", dut.cdb_tag, dut.cdb_val); else col = "";
        $write("%-7s | ", col);
        if (dut.c_fire) $sformat(col, "t%0d pc %h%0s", dut.head, dut.rob_pc[dut.head], dut.rob_fused[dut.head] ? " +br" : "");
        else            col = "";
        $write("%-13s | %0d", col, dut.count);
        if (dut.er) $write("  mispredict: recover, refetch at %h", dut.alu_o_rp);
        $display("");
    end
endmodule
