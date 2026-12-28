`timescale 1ns/1ps
module tb_gate;
    reg clk = 0, rst = 1; reg [7:0] n = 0; wire [7:0] out, pc, rpc; wire [15:0] ri; wire [31:0] rg;
    wire rv, h, ev, fw, fl, zf, pf, cf, of, af; integer k, i, e = 0, s, c;
    processor_pipe dut (.clk(clk), .rst(rst), .en(1'b1), .io_in(n), .io_out(out), .pc_out(pc), .retire_valid(rv), .retire_pc(rpc),
        .retire_instr(ri), .halted(h), .ex_valid(ev), .dbg_fwd(fw), .dbg_flush(fl), .zf(zf), .pf(pf), .cf(cf), .of(of), .af(af), .regs_flat(rg));
    always #7.5 clk = ~clk;
    initial begin
        for (k = 0; k < 12; k = k + 1) begin
            case (k) 0:i=0; 1:i=1; 2:i=2; 3:i=3; 4:i=5; 5:i=7; 6:i=10; 7:i=15; 8:i=22; 9:i=23; 10:i=40; default:i=60; endcase
            n = i; rst = 1; repeat (3) @(negedge clk); rst = 0; c = 0;
            while (h !== 1'b1 && c < 5000) begin @(negedge clk); c = c + 1; end
            s = (i * (i + 1) / 2) % 256;
            if ((h !== 1'b1 || out !== s[7:0])) begin e = e + 1; if (e < 6) $display("N=%0d out=%h want=%h halt=%b", i, out, s[7:0], h); end
            $display("N=%0d out=%0d want=%0d cycles=%0d halt=%b", i, out, s[7:0], c, h);
        end
        $display("done, errors %0d", e); $finish;
    end
endmodule
