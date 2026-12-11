// -----------------------------------------------------------------------------
// tb_bench.v  --  cycle counts of the three cores on the benchmark suite
//   For each benchmark the reference model computes the expected final state
//   (output port, registers, all of RAM); every core must match it.
//   The out-of-order core is built with the configuration given by the P_*
//   defines (sim/run_bench.sh runs all configurations).
//
//   Top-down accounting of the out-of-order core's dispatch slot (Yasin 2014):
//     retiring     slot used by an entry that commits
//     bad spec     slot used by an entry that is squashed, or lost while
//                  recovering from a mispredict (until the next dispatch)
//     frontend     no dispatch: fetch queue empty
//     backend      no dispatch: ROB / reservation station full, split by the
//                  instruction at the ROB head (memory, MUL/DIV, other)
//   One line per benchmark is written to bench.csv.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`ifndef P_FR
  `define P_FR 1
`endif
`ifndef P_LSPIPE
  `define P_LSPIPE 1
`endif
`ifndef P_ROB
  `define P_ROB 8
`endif
`ifndef P_FUSE
  `define P_FUSE 1
`endif
`ifndef P_BPRED
  `define P_BPRED 3
`endif
`ifndef P_EARLY
  `define P_EARLY 1
`endif
`ifndef P_MEMDEP
  `define P_MEMDEP 1
`endif
`ifndef P_PB
  `define P_PB 6
`endif
`ifndef P_GH
  `define P_GH 6
`endif
`ifndef CFG
  `define CFG "full"
`endif

module tb_bench;
    reg        clk = 0, rst = 1, en = 1;
    reg  [7:0] io_in = 8'd20;

    wire [7:0]  out_s, out_p, out_o;
    wire [31:0] regs_s, regs_p, regs_o;
    wire        rv_s, rv_p, rv_o, h_s, h_p, h_o, fu_o;
    wire [7:0]  u8a, u8b, u8c, u8d, u8e, u8f;
    wire [15:0] u16a, u16b, u16c, u16d;
    wire [14:0] uflags;
    wire [8:0]  udbg;

    processor u_s (.clk(clk), .rst(rst), .en(en), .io_in(io_in), .io_out(out_s),
        .pc_out(u8a), .retire_valid(rv_s), .retire_pc(u8b), .retire_instr(u16a), .halted(h_s),
        .ex_valid(udbg[0]), .dbg_fwd(udbg[1]), .dbg_flush(udbg[2]),
        .zf(uflags[0]), .pf(uflags[1]), .cf(uflags[2]), .of(uflags[3]), .af(uflags[4]), .regs_flat(regs_s));
    processor_pipe u_p (.clk(clk), .rst(rst), .en(en), .io_in(io_in), .io_out(out_p),
        .pc_out(u8c), .retire_valid(rv_p), .retire_pc(u8d), .retire_instr(u16b), .halted(h_p),
        .ex_valid(udbg[3]), .dbg_fwd(udbg[4]), .dbg_flush(udbg[5]),
        .zf(uflags[5]), .pf(uflags[6]), .cf(uflags[7]), .of(uflags[8]), .af(uflags[9]), .regs_flat(regs_p));
`ifdef V1
    assign fu_o = 1'b0;
    processor_ooo_v1 u_o (
        .clk(clk), .rst(rst), .en(en), .io_in(io_in), .io_out(out_o),
        .pc_out(u8e), .retire_valid(rv_o), .retire_pc(u8f), .retire_instr(u16c), .halted(h_o),
        .ex_valid(udbg[6]), .dbg_fwd(udbg[7]), .dbg_flush(udbg[8]),
        .zf(uflags[10]), .pf(uflags[11]), .cf(uflags[12]), .of(uflags[13]), .af(uflags[14]), .regs_flat(regs_o));
`else
    processor_ooo #(.FLAG_RENAME(`P_FR), .ROB(`P_ROB), .FUSE(`P_FUSE), .BPRED(`P_BPRED),
                    .EARLY(`P_EARLY), .MEMDEP(`P_MEMDEP), .LSPIPE(`P_LSPIPE), .PB(`P_PB), .GH(`P_GH)) u_o (
        .clk(clk), .rst(rst), .en(en), .io_in(io_in), .io_out(out_o),
        .pc_out(u8e), .retire_valid(rv_o), .retire_pc(u8f), .retire_instr(u16c),
        .retire_fused(fu_o), .retire_instr2(u16d), .halted(h_o),
        .ex_valid(udbg[6]), .dbg_fwd(udbg[7]), .dbg_flush(udbg[8]),
        .zf(uflags[10]), .pf(uflags[11]), .cf(uflags[12]), .of(uflags[13]), .af(uflags[14]), .regs_flat(regs_o));
`endif

    always #5 clk = ~clk;

    `include "ref_model.vh"
    `include "ref_cpu.vh"

    integer k, errors = 0, fd;
    integer n_ret, cyc_s, cyc_p, cyc_o, ret_s, ret_p, ret_o;
    integer done_s, done_p, done_o, c;
    // top-down and event counters (out-of-order core)
    integer t_ret, t_bad_slot, t_bad_rec, t_fe, t_be_mem, t_be_md, t_be_core;
    integer n_disp, n_commit, n_br, n_mp, n_fuse, n_fwd;
    reg     recovering;
    reg     mis [0:`P_ROB-1];

    task run(input [8*16-1:0] name, input [8*64-1:0] file, input [7:0] n);
        integer bad;
        begin
            $readmemh(file, m_rom);
            for (k = 0; k < 256; k = k + 1) begin
                u_s.MEM_inst.mem[k] = m_rom[k]; u_p.MEM_inst.mem[k] = m_rom[k]; u_o.MEM_inst.mem[k] = m_rom[k];
            end
            io_in = n;
            model_reset; n_ret = 0;
            while (!m_halted && n_ret < 100000) begin model_step(io_in); n_ret = n_ret + 1; end
            n_ret = n_ret - 1;                       // HLT not counted
            @(negedge clk) rst = 1; @(negedge clk) rst = 0;
            cyc_s = 0; cyc_p = 0; cyc_o = 0; ret_s = 0; ret_p = 0; ret_o = 0;
            done_s = 0; done_p = 0; done_o = 0;
            t_ret = 0; t_bad_slot = 0; t_bad_rec = 0; t_fe = 0; t_be_mem = 0; t_be_md = 0; t_be_core = 0;
            n_disp = 0; n_commit = 0; n_br = 0; n_mp = 0; n_fuse = 0; n_fwd = 0; recovering = 0;
            for (c = 0; c < 400000 && !(done_s && done_p && done_o); c = c + 1) begin
                @(posedge clk); #1;
            end
            bad = 0;
            if (out_s !== m_out || out_p !== m_out || out_o !== m_out) bad = 1;
            if (regs_s !== {m_r[3], m_r[2], m_r[1], m_r[0]} || regs_p !== {m_r[3], m_r[2], m_r[1], m_r[0]} ||
                regs_o !== {m_r[3], m_r[2], m_r[1], m_r[0]}) bad = 1;
            if (ret_s != n_ret || ret_p != n_ret || ret_o != n_ret) bad = 1;
            for (k = 0; k < 254; k = k + 1)
                if (u_s.DMEM_inst.mem[k] !== m_mem[k] || u_p.DMEM_inst.mem[k] !== m_mem[k] ||
                    u_o.DMEM_inst.mem[k] !== m_mem[k]) bad = 1;
            // slot accounting must add up
            t_ret = n_commit + 1; t_bad_slot = n_disp - n_commit - 1;   // + the HLT, which retires after the last counted cycle
`ifndef V1
            if (t_ret + t_bad_slot + t_bad_rec + t_fe + t_be_mem + t_be_md + t_be_core != cyc_o) bad = 1;
`else
            t_ret = 0; t_bad_slot = 0;
`endif
            if (bad) begin
                errors = errors + 1;
                $display("  ERROR %0s: out %h/%h/%h exp %h, retired %0d/%0d/%0d exp %0d", name,
                         out_s, out_p, out_o, m_out, ret_s, ret_p, ret_o, n_ret);
            end
            $display(" %-10s N=%3d | %5d instr | pipe %5d cyc CPI %0d.%02d | OoO %5d cyc IPC %0d.%02d | vs pipe %0d.%02dx | br %4d mp %3d fused %4d fwd %3d",
                     name, n, n_ret,
                     cyc_p, cyc_p / n_ret, (cyc_p * 100 / n_ret) % 100,
                     cyc_o, n_ret / cyc_o, (n_ret * 100 / cyc_o) % 100,
                     cyc_p / cyc_o, (cyc_p * 100 / cyc_o) % 100, n_br, n_mp, n_fuse, n_fwd);
            $fwrite(fd, "%0s,%0s,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d\n",
                    `CFG, name, n, n_ret, cyc_s, cyc_p, cyc_o,
                    t_ret, t_bad_slot + t_bad_rec, t_fe, t_be_mem, t_be_md, t_be_core,
                    n_br, n_mp, n_fuse, n_fwd, bad);
        end
    endtask

    // count cycles until each core's HLT reaches the point of retiring
    always @(posedge clk) if (!rst) begin
        if (!done_s) begin if (h_s && rv_s) done_s = 1; else begin cyc_s = cyc_s + 1; if (rv_s) ret_s = ret_s + 1; end end
        if (!done_p) begin if (h_p && rv_p) done_p = 1; else begin cyc_p = cyc_p + 1; if (rv_p) ret_p = ret_p + 1; end end
        if (!done_o) begin if (h_o && rv_o) done_o = 1; else begin cyc_o = cyc_o + 1; if (rv_o) ret_o = ret_o + 1 + fu_o; sample; end end
    end

    // top-down: called at each counted edge, sees the values from before the edge
`ifndef V1
    wire [4:0] head_op = u_o.rob_instr[u_o.head][15:11];
    task sample; begin
        if (u_o.d_fire) begin
            n_disp = n_disp + 1; recovering = 0;
            mis[u_o.tail] = 0;
            if (u_o.d_fuse) n_fuse = n_fuse + 1;
        end else if (recovering || u_o.rec)
            t_bad_rec = t_bad_rec + 1;
        else if (!u_o.fb_valid)
            t_fe = t_fe + 1;
        else if (u_o.count != 0 && (head_op >= 5'h11 && head_op <= 5'h14))
            t_be_mem = t_be_mem + 1;
        else if (u_o.count != 0 && (head_op == 5'h0D || head_op == 5'h0E))
            t_be_md = t_be_md + 1;
        else
            t_be_core = t_be_core + 1;
        if (u_o.rec) recovering = 1;
        if (u_o.er) mis[u_o.er_tag] = 1;
        if (u_o.ls_issue && u_o.sel_hit) n_fwd = n_fwd + 1;
        if (u_o.c_fire) begin
            n_commit = n_commit + 1;
            if (u_o.rob_br[u_o.head]) begin
                n_br = n_br + 1;
                if (mis[u_o.head] || u_o.flush) n_mp = n_mp + 1;
            end
        end
    end endtask
`else
    task sample; n_disp = n_disp + 1; endtask      // v1: no slot accounting
`endif

    initial begin
        fd = $fopen("bench.csv", "a");
        $display("\n=== OoO configuration %0s: FLAG_RENAME=%0d ROB=%0d FUSE=%0d BPRED=%0d EARLY=%0d MEMDEP=%0d ===",
                 `CFG, `P_FR, `P_ROB, `P_FUSE, `P_BPRED, `P_EARLY, `P_MEMDEP);
        run("sort",       "../bench/sort.hex",       8'd20);
        run("count_gt",   "../bench/count_gt.hex",   8'd60);
        run("hist",       "../bench/hist.hex",       8'd60);
        run("scale",      "../bench/scale.hex",      8'd40);
        run("pattern",    "../bench/pattern.hex",    8'd100);
        run("alu_loop",   "../bench/alu_loop.hex",   8'd100);
        run("mul_loop",   "../bench/mul_loop.hex",   8'd100);
        run("muldiv_mix", "../bench/muldiv_mix.hex", 8'd100);
        $fclose(fd);
        if (errors == 0) $display("tb_bench: PASS  (all cores match the reference model)");
        else             $display("tb_bench: FAIL  (%0d)", errors);
        $finish;
    end
endmodule
