// -----------------------------------------------------------------------------
// ooo_invariants.vh  --  invariants of the out-of-order core, checked after
//   every clock edge in tb_cpu (OOO build). They catch a broken internal state
//   when it happens, before it reaches architectural state (or even if it never does).
//     1. every tag held by an RS entry, a unit output register or the MUL/DIV
//        unit belongs to an in-flight ROB entry that has not completed yet
//     2. no tag is held in two places
//     3. a busy RAT entry points at the youngest in-flight writer of that register
//     4. the age matrices agree with the ROB order
//     5. ROB count and fetch-queue count are in range
// -----------------------------------------------------------------------------
integer inv_errors = 0;

function in_flight(input integer t);
    in_flight = ((t - dut.head) & (dut.ROB - 1)) < dut.count;
endfunction

function integer oage(input integer t);
    oage = (t - dut.head) & (dut.ROB - 1);
endfunction

task inv_fail(input [8*40-1:0] what, input integer a, input integer b);
    begin
        inv_errors = inv_errors + 1;
        errors = errors + 1;
        if (inv_errors <= 10) $display("  INVARIANT @%0t %0s (%0d, %0d)", $time, what, a, b);
    end
endtask

integer iv_n, iv_i, iv_j, iv_r, iv_t;
integer iv_tag [0:15];
reg     iv_w;

task check_invariants;
    begin
        if (dut.count > dut.ROB) inv_fail("ROB count", dut.count, dut.ROB);
        if (dut.fq_n > 4)        inv_fail("fetch queue count", dut.fq_n, 4);
        iv_n = 0;
        for (iv_i = 0; iv_i < 4; iv_i = iv_i + 1) begin
            if (dut.ra_busy[iv_i]) begin iv_tag[iv_n] = dut.ra_tag[iv_i]; iv_n = iv_n + 1; end
            if (dut.rl_busy[iv_i]) begin iv_tag[iv_n] = dut.rl_tag[iv_i]; iv_n = iv_n + 1; end
        end
        for (iv_i = 0; iv_i < 2; iv_i = iv_i + 1)
            if (dut.rm_busy[iv_i]) begin iv_tag[iv_n] = dut.rm_tag[iv_i]; iv_n = iv_n + 1; end
        if (dut.alu_o_v) begin iv_tag[iv_n] = dut.alu_o_tag; iv_n = iv_n + 1; end
        if (dut.ls_o_v)  begin iv_tag[iv_n] = dut.ls_o_tag;  iv_n = iv_n + 1; end
        if (dut.ls_m_v)  begin iv_tag[iv_n] = dut.ls_m_tag;  iv_n = iv_n + 1; end
        if (dut.MD_inst.running || dut.MD_inst.done) begin iv_tag[iv_n] = dut.md_tag; iv_n = iv_n + 1; end
        for (iv_i = 0; iv_i < iv_n; iv_i = iv_i + 1) begin
            if (!in_flight(iv_tag[iv_i]))         inv_fail("tag held but not in flight", iv_tag[iv_i], dut.head);
            else if (dut.rob_ready[iv_tag[iv_i]]) inv_fail("tag held but already complete", iv_tag[iv_i], 0);
            for (iv_j = iv_i + 1; iv_j < iv_n; iv_j = iv_j + 1)
                if (iv_tag[iv_i] == iv_tag[iv_j]) inv_fail("tag held twice", iv_tag[iv_i], iv_j);
        end
        for (iv_r = 0; iv_r < 5; iv_r = iv_r + 1)
            if (dut.rat_busy[iv_r]) begin
                iv_t = dut.rat_tag[iv_r];
                iv_w = (iv_r == 4) ? dut.rob_wr_flg[iv_t] : (dut.rob_wr_reg[iv_t] && dut.rob_rd[iv_t] == iv_r);
                if (!in_flight(iv_t) || !iv_w) inv_fail("RAT points at a non-writer", iv_r, iv_t);
                for (iv_j = 0; iv_j < dut.ROB; iv_j = iv_j + 1)
                    if (in_flight(iv_j) && oage(iv_j) > oage(iv_t) &&
                        ((iv_r == 4) ? dut.rob_wr_flg[iv_j] : (dut.rob_wr_reg[iv_j] && dut.rob_rd[iv_j] == iv_r)))
                        inv_fail("RAT not the youngest writer", iv_r, iv_j);
            end
        for (iv_i = 0; iv_i < 4; iv_i = iv_i + 1)
            for (iv_j = 0; iv_j < 4; iv_j = iv_j + 1) if (iv_i != iv_j) begin
                if (dut.ra_busy[iv_i] && dut.ra_busy[iv_j] &&
                    dut.ra_old[iv_i][iv_j] !== (oage(dut.ra_tag[iv_j]) < oage(dut.ra_tag[iv_i])))
                    inv_fail("ALU age matrix", iv_i, iv_j);
                if (dut.rl_busy[iv_i] && dut.rl_busy[iv_j] &&
                    dut.rl_old[iv_i][iv_j] !== (oage(dut.rl_tag[iv_j]) < oage(dut.rl_tag[iv_i])))
                    inv_fail("LS age matrix", iv_i, iv_j);
            end
        if (dut.rm_busy[0] && dut.rm_busy[1] &&
            dut.rm_old[0][1] !== (oage(dut.rm_tag[1]) < oage(dut.rm_tag[0])))
            inv_fail("MD age matrix", 0, 1);
    end
endtask
