`timescale 1ns/1ps
// Out-of-order core: Tomasulo with a reorder buffer
//   - 2-wide fetch into a 4-entry fetch queue; JMP and BEQ/BNE predicted at fetch
//     (static BTFN, bimodal, gshare or a McFarling tournament of the two)
//   - RAT renames R0-R3 and FLAGS (flags renamed like a 5th register)
//   - a flag-setting ALU op followed by BEQ/BNE is fused into one ROB entry
//   - RS_ALU (4) -> ALU, RS_MD (2) -> MUL/DIV, RS_LS (4) -> 2-stage load/store unit
//   - one CDB per cycle, oldest result first; in-order commit
//   - mispredict recovery at execute from per-branch RAT checkpoints
//   - stores write memory at commit; a load checks the addresses of older
//     stores and takes forwarded data from a matching one
module processor_ooo #(
    parameter PROGRAM_FILE = "../mem/program.hex",
    // 1: FLAGS is renamed like a register.
    // 0: ablation - a branch may not dispatch while an older flag-setter is in flight.
    parameter FLAG_RENAME  = 1,
    parameter ROB          = 8,   // reorder buffer entries (power of 2, >= 4)
    parameter FUSE         = 1,   // 1: ALU op + BEQ/BNE dispatch, execute and retire as one entry
    parameter BPRED        = 3,   // 0: static BTFN, 1: bimodal, 2: gshare, 3: tournament (bimodal + gshare + chooser)
    parameter EARLY        = 1,   // 1: recover when the branch executes, 0: when it commits
    parameter MEMDEP       = 1,   // 1: store-address check + forwarding, 0: loads wait for older stores to commit
    parameter LSPIPE       = 1,   // 1: load/store unit takes two stages (select + address, then RAM read)
    parameter PB           = 6,   // each predictor table: 2^PB two-bit counters
    parameter GH           = 6    // global history bits (2 <= GH <= PB)
) (
    input         clk,
    input         rst,
    input         en,
    input  [7:0]  io_in,
    output [7:0]  io_out,
    output [7:0]  pc_out,
    output        retire_valid,
    output [7:0]  retire_pc,
    output [15:0] retire_instr,
    output        retire_fused,   // the entry also retires the BEQ/BNE at retire_pc + 1
    output [15:0] retire_instr2,
    output        halted,
    output        ex_valid,       // ROB not empty (display shows the ROB head)
    output        dbg_fwd,        // CDB broadcast this cycle
    output        dbg_flush,      // mispredict recovery this cycle
    output        zf, pf, cf, of, af,
    output [31:0] regs_flat
);
    localparam TW = $clog2(ROB);
    localparam PN = 1 << PB;
    integer i, r;

    // ======================= opcodes ========================================
    localparam OP_MUL = 5'h0D, OP_DIV = 5'h0E, OP_NOP = 5'h0F, OP_LDI = 5'h10,
               OP_LD  = 5'h11, OP_ST  = 5'h12, OP_LDR = 5'h13, OP_STR = 5'h14,
               OP_JMP = 5'h15, OP_BEQ = 5'h16, OP_BNE = 5'h17;

    // ======================= architectural state ============================
    reg  [4:0]  aflags;                     // committed {AF, OF, CF, PF, ZF}
    reg         halted_r;

    // ======================= fetch and prediction ===========================
    reg  [7:0]  pc;
    reg  [GH-1:0] ghr;
    reg  [1:0]  pht_b [0:PN-1];             // bimodal, indexed by pc
    reg  [1:0]  pht_g [0:PN-1];             // gshare, indexed by pc ^ history
    reg  [1:0]  pht_c [0:PN-1];             // chooser, indexed by pc (>= 2: trust gshare)
    reg  [7:0]  fq_pc [0:3];
    reg  [15:0] fq_in [0:3];
    reg         fq_pr [0:3];                // predicted taken
    reg  [GH-1:0] fq_gh [0:3];              // history the prediction used
    reg  [1:0]  fq_h, fq_t;
    reg  [2:0]  fq_n;
    reg         stop_fetch;                 // HLT dispatched

    wire [7:0]  pc1 = pc + 8'd1;
    wire [15:0] i0, i1;

    memory #(.PROGRAM_FILE(PROGRAM_FILE)) MEM_inst (.addr(pc), .instr(i0), .addr2(pc1), .instr2(i1));

    function [PB-1:0] gidx;
        input [7:0]    p;
        input [GH-1:0] g;
        gidx = p[PB-1:0] ^ {{(PB-GH){1'b0}}, g};
    endfunction

    function choose;                        // final direction from the three counters
        input [1:0] b, g, c;
        choose = (BPRED == 1) ? b[1] : (BPRED == 2) ? g[1] : (c[1] ? g[1] : b[1]);
    endfunction

    wire          b0 = (i0[15:11] == OP_BEQ) || (i0[15:11] == OP_BNE);
    wire          b1 = (i1[15:11] == OP_BEQ) || (i1[15:11] == OP_BNE);
    wire          j0 = (i0[15:11] == OP_JMP);
    wire          j1 = (i1[15:11] == OP_JMP);
    wire [GH-1:0] g1 = b0 ? {ghr[GH-2:0], 1'b0} : ghr;   // slot 1 is used only if slot 0 falls through
    wire [1:0]    hb0 = pht_b[pc[PB-1:0]],  hg0 = pht_g[gidx(pc, ghr)], hc0 = pht_c[pc[PB-1:0]];
    wire [1:0]    hb1 = pht_b[pc1[PB-1:0]], hg1 = pht_g[gidx(pc1, g1)], hc1 = pht_c[pc1[PB-1:0]];
    wire          p0 = b0 && ((BPRED == 0) ? (i0[7:0] <= pc)  : choose(hb0, hg0, hc0));
    wire          p1 = b1 && ((BPRED == 0) ? (i1[7:0] <= pc1) : choose(hb1, hg1, hc1));
    wire          r0 = j0 | p0;                          // redirect after slot 0
    wire          r1 = j1 | p1;
    wire          f_go = (fq_n <= 3'd2) && !stop_fetch;

    // ======================= decode (fetch-queue head) =======================
    wire [1:0]  fq_h1    = fq_h + 2'd1;
    wire        fb_valid = (fq_n != 3'd0);
    wire [7:0]  fb_pc    = fq_pc[fq_h];
    wire [15:0] fb_instr = fq_in[fq_h];
    wire [15:0] fb_next  = fq_in[fq_h1];

    wire [3:0] d_alu_op;
    wire [1:0] d_rd, d_rs, d_wb_sel;
    wire [7:0] d_imm;
    wire       d_reg_write, d_flag_write, d_mem_write, d_addr_reg;
    wire       d_jump, d_beq, d_bne, d_halt, d_rd_used, d_rs_used;

    Controlunit CU_inst (
        .instr(fb_instr), .alu_op(d_alu_op), .rd(d_rd), .rs(d_rs), .imm(d_imm),
        .reg_write(d_reg_write), .flag_write(d_flag_write), .wb_sel(d_wb_sel),
        .mem_write(d_mem_write), .addr_reg(d_addr_reg),
        .jump(d_jump), .beq(d_beq), .bne(d_bne), .halt(d_halt),
        .rd_used(d_rd_used), .rs_used(d_rs_used)
    );

    wire [4:0]  d_op     = fb_instr[15:11];
    wire        d_is_md  = (d_op == OP_MUL) || (d_op == OP_DIV);
    wire        d_is_br  = d_beq | d_bne;
    wire        d_is_ls  = (d_op >= OP_LD) && (d_op <= OP_STR);
    wire        d_is_alu = ((d_op <= 5'h0E) && !d_is_md) || d_is_br;
    wire        d_none   = !(d_is_md || d_is_ls || d_is_alu);   // LDI, NOP, JMP, HLT, unused
    wire        n_br     = (fb_next[15:11] == OP_BEQ) || (fb_next[15:11] == OP_BNE);
    wire        d_fuse   = (FUSE != 0) && (fq_n >= 3'd2) && d_is_alu && !d_is_br && d_flag_write && n_br;
    wire        d_br     = d_is_br | d_fuse;               // the entry resolves a branch
    wire [15:0] d_bi     = d_fuse ? fb_next : fb_instr;     // that branch
    wire [7:0]  d_bpc    = d_fuse ? fb_pc + 8'd1 : fb_pc;
    wire        d_pred   = d_fuse ? fq_pr[fq_h1] : fq_pr[fq_h];

    // ======================= ROB ============================================
    reg         rob_ready   [0:ROB-1];
    reg  [7:0]  rob_pc      [0:ROB-1];
    reg  [15:0] rob_instr   [0:ROB-1];
    reg         rob_fused   [0:ROB-1];
    reg  [15:0] rob_bi      [0:ROB-1];      // branch instruction (target in [7:0])
    reg  [7:0]  rob_bpc     [0:ROB-1];      // branch pc
    reg  [GH-1:0] rob_gh    [0:ROB-1];
    reg         rob_wr_reg  [0:ROB-1];
    reg  [1:0]  rob_rd      [0:ROB-1];
    reg  [7:0]  rob_val     [0:ROB-1];
    reg         rob_wr_flg  [0:ROB-1];
    reg  [4:0]  rob_flg     [0:ROB-1];
    reg         rob_store   [0:ROB-1];
    reg         rob_sa_v    [0:ROB-1];      // store address known
    reg  [7:0]  rob_st_addr [0:ROB-1];
    reg  [7:0]  rob_st_data [0:ROB-1];
    reg         rob_br      [0:ROB-1];
    reg         rob_pred    [0:ROB-1];
    reg         rob_taken   [0:ROB-1];
    reg         rob_halt    [0:ROB-1];
    reg  [4:0]      ck_busy [0:ROB-1];      // RAT checkpoint taken when a branch dispatches
    reg  [5*TW-1:0] ck_tag  [0:ROB-1];
    reg  [TW-1:0] head, tail;
    reg  [TW:0]   count;

    // ======================= RAT (R0-R3, FLAGS = 4) ==========================
    reg           rat_busy [0:4];
    reg  [TW-1:0] rat_tag  [0:4];

    // ======================= reservation stations ===========================
    // operand A = Rd value, B = Rs value, F = flags (unfused branches only)
    reg         ra_busy [0:3];  reg [TW-1:0] ra_tag [0:3];  reg [4:0] ra_op [0:3];
    reg         ra_ar   [0:3];  reg [7:0] ra_av  [0:3];  reg [TW-1:0] ra_aq [0:3];
    reg         ra_br   [0:3];  reg [7:0] ra_bv  [0:3];  reg [TW-1:0] ra_bq [0:3];
    reg         ra_fr   [0:3];  reg [4:0] ra_fv  [0:3];  reg [TW-1:0] ra_fq [0:3];
    reg         ra_fu   [0:3];  reg       ra_fe  [0:3];  // fused, fused branch is BEQ
    reg         ra_pr   [0:3];  reg [7:0] ra_rp  [0:3];  // predicted taken, pc to resume at if wrong
    // age matrices: bit j of xx_old[i] = entry j is older than entry i
    // (Sassone et al., ISCA 2007) -> oldest-ready pick without age compares
    reg  [3:0]  ra_old  [0:3];
    reg  [1:0]  rm_old  [0:1];
    reg  [3:0]  rl_old  [0:3];

    reg         rm_busy [0:1];  reg [TW-1:0] rm_tag [0:1];  reg [4:0] rm_op [0:1];
    reg         rm_ar   [0:1];  reg [7:0] rm_av  [0:1];  reg [TW-1:0] rm_aq [0:1];
    reg         rm_br   [0:1];  reg [7:0] rm_bv  [0:1];  reg [TW-1:0] rm_bq [0:1];

    reg         rl_busy [0:3];  reg [TW-1:0] rl_tag [0:3];  reg [4:0] rl_op [0:3];
    reg         rl_ar   [0:3];  reg [7:0] rl_av  [0:3];  reg [TW-1:0] rl_aq [0:3];
    reg         rl_br   [0:3];  reg [7:0] rl_bv  [0:3];  reg [TW-1:0] rl_bq [0:3];
    reg  [7:0]  rl_imm  [0:3];

    // ======================= functional-unit output registers ===============
    reg         alu_o_v;  reg [TW-1:0] alu_o_tag;  reg [7:0] alu_o_val;
    reg  [4:0]  alu_o_flg; reg alu_o_taken;
    reg         alu_o_br;  reg alu_o_pr;  reg [7:0] alu_o_rp;   // branch, its prediction, correct pc if wrong
    reg         ls_o_v;   reg [TW-1:0] ls_o_tag;   reg [7:0] ls_o_val;
    reg  [7:0]  ls_o_addr; reg [7:0] ls_o_data;
    reg         ls_m_v;   reg [TW-1:0] ls_m_tag;   reg [7:0] ls_m_addr, ls_m_data, ls_m_hd;
    reg         ls_m_hit;                           // LSPIPE: between address and RAM read

    wire          md_busy, md_done;
    wire [7:0]    md_y;
    wire [4:0]    md_flg;
    wire [TW-1:0] md_tag;

    // ======================= register file (architectural) ==================
    wire [7:0]  arf_a, arf_b;
    wire        c_fire;                     // commit this cycle

    Register REG_inst (
        .clk(clk), .rst(rst), .we(c_fire & rob_wr_reg[head]),
        .waddr(rob_rd[head]), .wdata(rob_val[head]),
        .raddr_a(d_rd), .raddr_b(d_rs),
        .rdata_a(arf_a), .rdata_b(arf_b),
        .regs_flat(regs_flat)
    );

    function [1:0] sat;                     // 2-bit saturating counter step
        input [1:0] v;
        input       up;
        sat = up ? ((v == 2'b11) ? v : v + 2'b01) : ((v == 2'b00) ? v : v - 2'b01);
    endfunction

    // age of a ROB tag relative to the head (0 = oldest)
    function [TW-1:0] age;
        input [TW-1:0] t;
        input [TW-1:0] h;
        age = t - h;
    endfunction

    // ======================= CDB arbitration (oldest first) =================
    reg          cdb_v;
    reg [TW-1:0] cdb_tag;
    reg [7:0]    cdb_val, cdb_addr, cdb_data;
    reg [4:0]    cdb_flg;
    reg          cdb_taken;
    reg          g_alu, g_md, g_ls;

    always @(*) begin
        g_alu = 1'b0; g_md = 1'b0; g_ls = 1'b0;
        if (md_done && (!alu_o_v || age(md_tag, head) < age(alu_o_tag, head))
                    && (!ls_o_v  || age(md_tag, head) < age(ls_o_tag,  head)))
            g_md = 1'b1;
        else if (ls_o_v && (!alu_o_v || age(ls_o_tag, head) < age(alu_o_tag, head)))
            g_ls = 1'b1;
        else if (alu_o_v)
            g_alu = 1'b1;

        cdb_v = g_alu | g_md | g_ls;
        cdb_tag = {TW{1'b0}}; cdb_val = 8'd0; cdb_flg = 5'd0; cdb_taken = 1'b0;
        cdb_addr = 8'd0; cdb_data = 8'd0;
        if (g_md) begin
            cdb_tag = md_tag; cdb_val = md_y; cdb_flg = md_flg;
        end else if (g_ls) begin
            cdb_tag = ls_o_tag; cdb_val = ls_o_val; cdb_addr = ls_o_addr; cdb_data = ls_o_data;
        end else if (g_alu) begin
            cdb_tag = alu_o_tag; cdb_val = alu_o_val; cdb_flg = alu_o_flg; cdb_taken = alu_o_taken;
        end
    end

    // ======================= dispatch: operand lookup =======================
    reg          sa_r, sb_r, sf_r;
    reg [7:0]    sa_v, sb_v;
    reg [4:0]    sf_v;
    reg [TW-1:0] sa_q, sb_q, sf_q;

    always @(*) begin
        // A = Rd
        sa_q = rat_tag[d_rd]; sa_v = 8'd0; sa_r = 1'b0;
        if (!d_rd_used)                          begin sa_r = 1'b1; end
        else if (!rat_busy[d_rd])                begin sa_r = 1'b1; sa_v = arf_a; end
        else if (rob_ready[sa_q])                begin sa_r = 1'b1; sa_v = rob_val[sa_q]; end
        else if (cdb_v && cdb_tag == sa_q)       begin sa_r = 1'b1; sa_v = cdb_val; end
        // B = Rs
        sb_q = rat_tag[d_rs]; sb_v = 8'd0; sb_r = 1'b0;
        if (!d_rs_used)                          begin sb_r = 1'b1; end
        else if (!rat_busy[d_rs])                begin sb_r = 1'b1; sb_v = arf_b; end
        else if (rob_ready[sb_q])                begin sb_r = 1'b1; sb_v = rob_val[sb_q]; end
        else if (cdb_v && cdb_tag == sb_q)       begin sb_r = 1'b1; sb_v = cdb_val; end
        // F = FLAGS (unfused branches)
        sf_q = rat_tag[4]; sf_v = 5'd0; sf_r = 1'b0;
        if (!d_is_br)                            begin sf_r = 1'b1; end
        else if (!rat_busy[4])                   begin sf_r = 1'b1; sf_v = aflags; end
        else if (rob_ready[sf_q])                begin sf_r = 1'b1; sf_v = rob_flg[sf_q]; end
        else if (cdb_v && cdb_tag == sf_q)       begin sf_r = 1'b1; sf_v = cdb_flg; end
    end

    // RAT as it will be after this dispatch (saved as the branch checkpoint)
    reg [4:0]      nx_busy;
    reg [5*TW-1:0] nx_tag;
    always @(*) begin
        for (r = 0; r < 5; r = r + 1) begin
            if ((r < 4 && d_reg_write && d_rd == r) || (r == 4 && d_flag_write)) begin
                nx_busy[r] = 1'b1; nx_tag[r*TW +: TW] = tail;
            end else begin
                nx_busy[r] = rat_busy[r]; nx_tag[r*TW +: TW] = rat_tag[r];
            end
        end
    end

    // ======================= free RS slots ==================================
    reg       ra_free_v, rm_free_v, rl_free_v;
    reg [1:0] ra_free, rl_free;
    reg       rm_free;
    always @(*) begin
        ra_free_v = 1'b0; ra_free = 2'd0;
        for (i = 3; i >= 0; i = i - 1) if (!ra_busy[i]) begin ra_free_v = 1'b1; ra_free = i; end
        rm_free_v = 1'b0; rm_free = 1'b0;
        for (i = 1; i >= 0; i = i - 1) if (!rm_busy[i]) begin rm_free_v = 1'b1; rm_free = i; end
        rl_free_v = 1'b0; rl_free = 2'd0;
        for (i = 3; i >= 0; i = i - 1) if (!rl_busy[i]) begin rl_free_v = 1'b1; rl_free = i; end
    end

    // ======================= commit =========================================
    wire          c_ok      = (count != 0) && rob_ready[head] && !halted_r;
    assign        c_fire    = en & c_ok;
    wire          c_mispred = rob_br[head] && (rob_taken[head] != rob_pred[head]);
    wire          flush     = (EARLY == 0) && c_fire && c_mispred;
    wire [7:0]    c_target  = rob_taken[head] ? rob_bi[head][7:0] : rob_bpc[head] + 8'd1;
    wire [PB-1:0] c_ib      = rob_bpc[head][PB-1:0];
    wire [PB-1:0] c_ig      = gidx(rob_bpc[head], rob_gh[head]);
    wire [1:0]    c_b       = pht_b[c_ib];
    wire [1:0]    c_g       = pht_g[c_ig];
    wire [1:0]    c_c       = pht_c[c_ib];
    wire [TW-1:0] head_n    = head + {{(TW-1){1'b0}}, c_fire};

    // ======================= recovery at execute ============================
    // starts as soon as the ALU output register holds a mispredicted branch
    wire          er        = (EARLY != 0) && alu_o_v && alu_o_br && (alu_o_taken != alu_o_pr) && !flush;
    wire [TW-1:0] er_tag    = alu_o_tag;
    wire [TW-1:0] er_age    = age(er_tag, head);
    wire          rec       = flush | er;
    wire          md_kill   = er && (age(md_tag, head) > er_age);

    // checkpoint entries still in flight after this cycle's commit stay renamed
    reg [4:0]      rs_busy;
    reg [TW-1:0]   ck_t;
    always @(*) begin
        for (r = 0; r < 5; r = r + 1) begin
            ck_t = ck_tag[er_tag][r*TW +: TW];
            rs_busy[r] = ck_busy[er_tag][r] && (age(ck_t, head_n) <= age(er_tag, head_n));
        end
    end

    // ======================= dispatch =======================================
    wire d_space = d_is_alu ? ra_free_v : d_is_md ? rm_free_v : d_is_ls ? rl_free_v : 1'b1;
    wire d_flag_wait = (FLAG_RENAME == 0) && d_br && rat_busy[4];
    wire d_fire  = en && fb_valid && !stop_fetch && !halted_r && !rec &&
                   (count != ROB) && d_space && !d_flag_wait;

    // ======================= issue selection (oldest ready) =================
    reg          ra_sel_v, rm_sel_v, rl_sel_v;
    reg [1:0]    ra_sel, rl_sel;
    reg          rm_sel;
    reg [3:0]    ra_rdy, rl_rdy, rl_hit, ra_bsy, rl_bsy;
    reg [1:0]    rm_rdy, rm_bsy;
    reg [TW-1:0] l_fi;
    reg [3:0]    rl_ok, rl_go_q, rl_fh_q;       // store check, registered: used one cycle later
    reg [TW-1:0] rl_fi_q [0:3];
    reg [TW-1:0] rl_fi [0:3];
    reg [TW-1:0] la;
    reg          l_st, l_unk, l_two, l_h, l_hrdy, o, sel_hit;
    reg [7:0]    l_a, sel_hd;
    integer      e;

    always @(*) begin
        for (i = 0; i < 4; i = i + 1) begin
            ra_bsy[i] = ra_busy[i];
            rl_bsy[i] = rl_busy[i];
            ra_rdy[i] = ra_busy[i] && ra_ar[i] && ra_br[i] && ra_fr[i];
            l_st = (rl_op[i] == OP_ST) || (rl_op[i] == OP_STR);
            l_a  = (rl_op[i] == OP_LDR || rl_op[i] == OP_STR) ? rl_bv[i] : rl_imm[i];
            la   = age(rl_tag[i], head);
            // every ROB slot is checked in parallel: an older store with an
            // unknown address blocks the load; one older store to the same
            // address forwards its data (when ready); two of them block
            l_unk = 1'b0; l_h = 1'b0; l_two = 1'b0; l_hrdy = 1'b0; l_fi = {TW{1'b0}};
            for (e = 0; e < ROB; e = e + 1) begin
                o = rob_store[e] && (age(e, head) < la);
                if (o && (MEMDEP == 0 || !rob_sa_v[e]))
                    l_unk = 1'b1;
                else if (o && rob_st_addr[e] == l_a && l_a != 8'hFF) begin
                    l_two = l_h; l_h = 1'b1;
                    l_hrdy = rob_ready[e]; l_fi = e;
                end
            end
            rl_ok[i]  = rl_busy[i] && rl_ar[i] && rl_br[i] && !(l_unk || l_two || (l_h && !l_hrdy));
            rl_hit[i] = l_h;
            rl_fi[i]  = l_fi;
            // the pick uses last cycle's check: the check only gets more permissive
            // over time, and a forwarded store's data stays in its ROB entry
            rl_rdy[i] = rl_busy[i] && rl_ar[i] && rl_br[i] && (l_st || rl_go_q[i]);
        end
        for (i = 0; i < 2; i = i + 1) begin
            rm_bsy[i] = rm_busy[i];
            rm_rdy[i] = rm_busy[i] && rm_ar[i] && rm_br[i];
        end
        // pick the ready entry with no older ready entry
        ra_sel_v = 1'b0; ra_sel = 2'd0;
        for (i = 0; i < 4; i = i + 1)
            if (ra_rdy[i] && (ra_rdy & ra_old[i]) == 4'd0) begin ra_sel_v = 1'b1; ra_sel = i; end
        rm_sel_v = 1'b0; rm_sel = 1'b0;
        for (i = 0; i < 2; i = i + 1)
            if (rm_rdy[i] && (rm_rdy & rm_old[i]) == 2'd0) begin rm_sel_v = 1'b1; rm_sel = i; end
        rl_sel_v = 1'b0; rl_sel = 2'd0;
        for (i = 0; i < 4; i = i + 1)
            if (rl_rdy[i] && (rl_rdy & rl_old[i]) == 4'd0) begin rl_sel_v = 1'b1; rl_sel = i; end
        sel_hit = rl_fh_q[rl_sel] && !(rl_op[rl_sel] == OP_ST || rl_op[rl_sel] == OP_STR);
        sel_hd  = rob_st_data[rl_fi_q[rl_sel]];
    end

    wire alu_issue = ra_sel_v && (!alu_o_v || g_alu) && !rec;
    wire md_issue  = rm_sel_v && !md_busy && !rec;
    wire ls_m_go   = (LSPIPE != 0) && ls_m_v && (!ls_o_v || g_ls) && !rec;
    wire ls_issue  = rl_sel_v && !rec && ((LSPIPE != 0) ? (!ls_m_v || ls_m_go) : (!ls_o_v || g_ls));

    // ---- ALU unit ----
    wire [4:0] x_op = ra_op[ra_sel];
    wire [7:0] x_y;
    wire       x_zf, x_pf, x_cf, x_of, x_af;
    ALU #(.MULDIV(0)) ALU_inst (
        .a(ra_av[ra_sel]), .b(ra_bv[ra_sel]), .op(x_op[3:0]), .result(x_y),
        .zf(x_zf), .pf(x_pf), .cf(x_cf), .of(x_of), .af(x_af)
    );
    wire x_br    = ra_fu[ra_sel] || (x_op == OP_BEQ) || (x_op == OP_BNE);
    wire x_taken = ra_fu[ra_sel] ? (ra_fe[ra_sel] ? x_zf : ~x_zf)
                                 : ((x_op == OP_BEQ) ? ra_fv[ra_sel][0] : ~ra_fv[ra_sel][0]);

    // ---- MUL/DIV unit ----
    muldiv #(.TW(TW)) MD_inst (
        .clk(clk), .rst(rst), .en(en), .flush(flush | md_kill),
        .start(md_issue), .is_div(rm_op[rm_sel] == OP_DIV),
        .a(rm_av[rm_sel]), .b(rm_bv[rm_sel]), .tag_in(rm_tag[rm_sel]),
        .ack(g_md & en),
        .busy(md_busy), .done(md_done), .result(md_y), .flags(md_flg), .tag(md_tag)
    );

    // ---- load/store unit ----
    wire [4:0] l_op   = rl_op[rl_sel];
    wire [7:0] l_addr = (l_op == OP_LDR || l_op == OP_STR) ? rl_bv[rl_sel] : rl_imm[rl_sel];
    wire [7:0] l_rdata;

    data_mem DMEM_inst (
        .clk(clk), .rst(rst), .we(c_fire & rob_store[head]),
        .waddr(rob_st_addr[head]), .wdata(rob_st_data[head]),
        .raddr((LSPIPE != 0) ? ls_m_addr : l_addr), .rdata(l_rdata),
        .io_in(io_in), .io_out(io_out)
    );

    // ======================= sequential update ==============================
    always @(posedge clk) begin
        if (rst) begin
            pc <= 8'h00; ghr <= {GH{1'b0}};
            fq_h <= 2'd0; fq_t <= 2'd0; fq_n <= 3'd0;
            stop_fetch <= 1'b0; halted_r <= 1'b0; aflags <= 5'b00000;
            head <= {TW{1'b0}}; tail <= {TW{1'b0}}; count <= {(TW+1){1'b0}};
            alu_o_v <= 1'b0; ls_o_v <= 1'b0; ls_m_v <= 1'b0; rl_go_q <= 4'd0;
            for (i = 0; i < PN; i = i + 1) begin pht_b[i] <= 2'b10; pht_g[i] <= 2'b10; pht_c[i] <= 2'b01; end
            for (i = 0; i < 5; i = i + 1) begin rat_busy[i] <= 1'b0; rat_tag[i] <= {TW{1'b0}}; end
            for (i = 0; i < 4; i = i + 1) begin ra_busy[i] <= 1'b0; rl_busy[i] <= 1'b0; end
            for (i = 0; i < 2; i = i + 1) rm_busy[i] <= 1'b0;
            for (i = 0; i < ROB; i = i + 1) begin
                rob_ready[i] <= 1'b0; rob_store[i] <= 1'b0; rob_br[i] <= 1'b0;
                rob_halt[i] <= 1'b0; rob_wr_reg[i] <= 1'b0; rob_wr_flg[i] <= 1'b0;
                rob_fused[i] <= 1'b0;
            end
        end else if (en && !halted_r) begin
            rl_go_q <= flush ? 4'd0 : rl_ok;
            rl_fh_q <= rl_hit;
            for (i = 0; i < 4; i = i + 1) rl_fi_q[i] <= rl_fi[i];
            // -------------------- commit --------------------
            if (c_fire) begin
                if (rob_wr_flg[head]) aflags <= rob_flg[head];
                if (rob_halt[head])   halted_r <= 1'b1;
                rob_store[head] <= 1'b0;          // no longer an "older store"
                head <= head_n;
                // free the rename if this entry is still the latest producer
                if (rob_wr_reg[head] && rat_busy[rob_rd[head]] && rat_tag[rob_rd[head]] == head)
                    rat_busy[rob_rd[head]] <= 1'b0;
                if (rob_wr_flg[head] && rat_busy[4] && rat_tag[4] == head)
                    rat_busy[4] <= 1'b0;
                // train the predictor with the committed outcome
                if (rob_br[head] && BPRED != 0) begin
                    pht_b[c_ib] <= sat(c_b, rob_taken[head]);
                    pht_g[c_ig] <= sat(c_g, rob_taken[head]);
                    if (c_b[1] != c_g[1])                    // chooser moves toward the one that was right
                        pht_c[c_ib] <= sat(c_c, c_g[1] == rob_taken[head]);
                end
            end

            if (flush) begin
                // -------------------- recovery at commit (EARLY = 0) --------------------
                head <= {TW{1'b0}}; tail <= {TW{1'b0}}; count <= {(TW+1){1'b0}};
                for (i = 0; i < ROB; i = i + 1) begin rob_ready[i] <= 1'b0; rob_store[i] <= 1'b0; end
                for (i = 0; i < 5; i = i + 1) rat_busy[i] <= 1'b0;
                for (i = 0; i < 4; i = i + 1) begin ra_busy[i] <= 1'b0; rl_busy[i] <= 1'b0; end
                for (i = 0; i < 2; i = i + 1) rm_busy[i] <= 1'b0;
                alu_o_v <= 1'b0; ls_o_v <= 1'b0; ls_m_v <= 1'b0;
                fq_h <= 2'd0; fq_t <= 2'd0; fq_n <= 3'd0; stop_fetch <= 1'b0;
                ghr <= {rob_gh[head][GH-2:0], rob_taken[head]};
                pc <= c_target;
            end else begin
                // -------------------- CDB write-back + wakeup --------------------
                if (cdb_v) begin
                    rob_ready[cdb_tag]   <= 1'b1;
                    rob_val[cdb_tag]     <= cdb_val;
                    rob_flg[cdb_tag]     <= cdb_flg;
                    rob_taken[cdb_tag]   <= cdb_taken;
                    rob_st_addr[cdb_tag] <= cdb_addr;
                    rob_st_data[cdb_tag] <= cdb_data;
                    for (i = 0; i < 4; i = i + 1) begin
                        if (ra_busy[i] && !ra_ar[i] && ra_aq[i] == cdb_tag) begin ra_ar[i] <= 1'b1; ra_av[i] <= cdb_val; end
                        if (ra_busy[i] && !ra_br[i] && ra_bq[i] == cdb_tag) begin ra_br[i] <= 1'b1; ra_bv[i] <= cdb_val; end
                        if (ra_busy[i] && !ra_fr[i] && ra_fq[i] == cdb_tag) begin ra_fr[i] <= 1'b1; ra_fv[i] <= cdb_flg; end
                        if (rl_busy[i] && !rl_ar[i] && rl_aq[i] == cdb_tag) begin rl_ar[i] <= 1'b1; rl_av[i] <= cdb_val; end
                        if (rl_busy[i] && !rl_br[i] && rl_bq[i] == cdb_tag) begin
                            rl_br[i] <= 1'b1; rl_bv[i] <= cdb_val;
                            if (rl_op[i] == OP_STR) begin             // store address now known
                                rob_sa_v[rl_tag[i]] <= 1'b1; rob_st_addr[rl_tag[i]] <= cdb_val;
                            end
                        end
                    end
                    for (i = 0; i < 2; i = i + 1) begin
                        if (rm_busy[i] && !rm_ar[i] && rm_aq[i] == cdb_tag) begin rm_ar[i] <= 1'b1; rm_av[i] <= cdb_val; end
                        if (rm_busy[i] && !rm_br[i] && rm_bq[i] == cdb_tag) begin rm_br[i] <= 1'b1; rm_bv[i] <= cdb_val; end
                    end
                end

                // -------------------- issue --------------------
                if (alu_issue) begin
                    ra_busy[ra_sel] <= 1'b0;
                    alu_o_v <= 1'b1; alu_o_tag <= ra_tag[ra_sel];
                    alu_o_val <= x_y; alu_o_flg <= {x_af, x_of, x_cf, x_pf, x_zf};
                    alu_o_taken <= x_taken;
                    alu_o_br <= x_br; alu_o_pr <= ra_pr[ra_sel];
                    alu_o_rp <= ra_rp[ra_sel];
                end else if (g_alu)
                    alu_o_v <= 1'b0;
                if (md_issue)
                    rm_busy[rm_sel] <= 1'b0;
                if (LSPIPE != 0) begin
                    if (ls_issue) begin
                        rl_busy[rl_sel] <= 1'b0;
                        ls_m_v <= 1'b1; ls_m_tag <= rl_tag[rl_sel];
                        ls_m_addr <= l_addr; ls_m_data <= rl_av[rl_sel];
                        ls_m_hit <= sel_hit; ls_m_hd <= sel_hd;
                    end else if (ls_m_go)
                        ls_m_v <= 1'b0;
                    if (ls_m_go) begin
                        ls_o_v <= 1'b1; ls_o_tag <= ls_m_tag;
                        ls_o_val <= ls_m_hit ? ls_m_hd : l_rdata;
                        ls_o_addr <= ls_m_addr; ls_o_data <= ls_m_data;
                    end else if (g_ls)
                        ls_o_v <= 1'b0;
                end else if (ls_issue) begin
                    rl_busy[rl_sel] <= 1'b0;
                    ls_o_v <= 1'b1; ls_o_tag <= rl_tag[rl_sel];
                    ls_o_val <= sel_hit ? sel_hd : l_rdata;
                    ls_o_addr <= l_addr; ls_o_data <= rl_av[rl_sel];
                end else if (g_ls)
                    ls_o_v <= 1'b0;

                // -------------------- dispatch --------------------
                if (d_fire) begin
                    rob_ready[tail]   <= d_none;
                    rob_pc[tail]      <= fb_pc;
                    rob_instr[tail]   <= fb_instr;
                    rob_fused[tail]   <= d_fuse;
                    rob_bi[tail]      <= d_bi;
                    rob_bpc[tail]     <= d_bpc;
                    rob_gh[tail]      <= d_fuse ? fq_gh[fq_h1] : fq_gh[fq_h];
                    rob_wr_reg[tail]  <= d_reg_write;
                    rob_rd[tail]      <= d_rd;
                    rob_val[tail]     <= d_imm;            // final value for LDI
                    rob_wr_flg[tail]  <= d_flag_write;
                    rob_store[tail]   <= d_mem_write;
                    rob_sa_v[tail]    <= (d_op == OP_ST) || (d_op == OP_STR && sb_r);
                    rob_st_addr[tail] <= (d_op == OP_ST) ? d_imm : sb_v;
                    rob_br[tail]      <= d_br;
                    rob_pred[tail]    <= d_pred;
                    rob_halt[tail]    <= d_halt;
                    ck_busy[tail]     <= nx_busy;
                    ck_tag[tail]      <= nx_tag;
                    tail <= tail + {{(TW-1){1'b0}}, 1'b1};
                    if (d_reg_write)  begin rat_busy[d_rd] <= 1'b1; rat_tag[d_rd] <= tail; end
                    if (d_flag_write) begin rat_busy[4]    <= 1'b1; rat_tag[4]    <= tail; end
                    if (d_halt) stop_fetch <= 1'b1;

                    if (d_is_alu)
                        for (i = 0; i < 4; i = i + 1)
                            ra_old[i] <= (i == ra_free) ? ra_bsy : (ra_old[i] & ~(4'b0001 << ra_free));
                    if (d_is_md)
                        for (i = 0; i < 2; i = i + 1)
                            rm_old[i] <= (i == rm_free) ? rm_bsy : (rm_old[i] & ~(2'b01 << rm_free));
                    if (d_is_ls)
                        for (i = 0; i < 4; i = i + 1)
                            rl_old[i] <= (i == rl_free) ? rl_bsy : (rl_old[i] & ~(4'b0001 << rl_free));
                    if (d_is_alu) begin
                        ra_busy[ra_free] <= 1'b1; ra_tag[ra_free] <= tail; ra_op[ra_free] <= d_op;
                        ra_ar[ra_free] <= sa_r; ra_av[ra_free] <= sa_v; ra_aq[ra_free] <= sa_q;
                        ra_br[ra_free] <= sb_r; ra_bv[ra_free] <= sb_v; ra_bq[ra_free] <= sb_q;
                        ra_fr[ra_free] <= sf_r; ra_fv[ra_free] <= sf_v; ra_fq[ra_free] <= sf_q;
                        ra_fu[ra_free] <= d_fuse; ra_fe[ra_free] <= (fb_next[15:11] == OP_BEQ);
                        ra_pr[ra_free] <= d_pred; ra_rp[ra_free] <= d_pred ? d_bpc + 8'd1 : d_bi[7:0];
                    end
                    if (d_is_md) begin
                        rm_busy[rm_free] <= 1'b1; rm_tag[rm_free] <= tail; rm_op[rm_free] <= d_op;
                        rm_ar[rm_free] <= sa_r; rm_av[rm_free] <= sa_v; rm_aq[rm_free] <= sa_q;
                        rm_br[rm_free] <= sb_r; rm_bv[rm_free] <= sb_v; rm_bq[rm_free] <= sb_q;
                    end
                    if (d_is_ls) begin
                        rl_busy[rl_free] <= 1'b1; rl_tag[rl_free] <= tail; rl_op[rl_free] <= d_op;
                        rl_ar[rl_free] <= sa_r; rl_av[rl_free] <= sa_v; rl_aq[rl_free] <= sa_q;
                        rl_br[rl_free] <= sb_r; rl_bv[rl_free] <= sb_v; rl_bq[rl_free] <= sb_q;
                        rl_imm[rl_free] <= d_imm;
                    end
                end
                count <= count + {{TW{1'b0}}, d_fire} - {{TW{1'b0}}, c_fire};

                // -------------------- fetch --------------------
                fq_h <= fq_h + (d_fire ? (d_fuse ? 2'd2 : 2'd1) : 2'd0);
                if (f_go) begin
                    fq_pc[fq_t] <= pc;  fq_in[fq_t] <= i0;  fq_pr[fq_t] <= p0;  fq_gh[fq_t] <= ghr;
                    if (!r0) begin
                        fq_pc[fq_t + 2'd1] <= pc1; fq_in[fq_t + 2'd1] <= i1;
                        fq_pr[fq_t + 2'd1] <= p1;  fq_gh[fq_t + 2'd1] <= g1;
                    end
                    fq_t <= fq_t + (r0 ? 2'd1 : 2'd2);
                    pc   <= r0 ? i0[7:0] : r1 ? i1[7:0] : pc + 8'd2;
                    if (r0)
                        ghr <= b0 ? {ghr[GH-2:0], 1'b1} : ghr;
                    else if (b1)
                        ghr <= {g1[GH-2:0], p1};
                    else
                        ghr <= g1;
                end
                fq_n <= fq_n - (d_fire ? (d_fuse ? 3'd2 : 3'd1) : 3'd0)
                             + (f_go ? (r0 ? 3'd1 : 3'd2) : 3'd0);

                // -------------------- recovery at execute --------------------
                if (er) begin
                    tail  <= er_tag + {{(TW-1){1'b0}}, 1'b1};
                    count <= {1'b0, er_age} + {{TW{1'b0}}, 1'b1} - {{TW{1'b0}}, c_fire};
                    rob_pred[er_tag] <= alu_o_taken;
                    alu_o_pr <= alu_o_taken;                  // recover only once
                    for (i = 0; i < 4; i = i + 1) begin
                        if (age(ra_tag[i], head) > er_age) ra_busy[i] <= 1'b0;
                        if (age(rl_tag[i], head) > er_age) rl_busy[i] <= 1'b0;
                    end
                    for (i = 0; i < 2; i = i + 1)
                        if (age(rm_tag[i], head) > er_age) rm_busy[i] <= 1'b0;
                    if (ls_o_v && age(ls_o_tag, head) > er_age) ls_o_v <= 1'b0;
                    if (ls_m_v && age(ls_m_tag, head) > er_age) ls_m_v <= 1'b0;
                    for (i = 0; i < 5; i = i + 1) begin
                        rat_busy[i] <= rs_busy[i];
                        rat_tag[i]  <= ck_tag[er_tag][i*TW +: TW];
                    end
                    fq_h <= 2'd0; fq_t <= 2'd0; fq_n <= 3'd0; stop_fetch <= 1'b0;
                    ghr <= {rob_gh[er_tag][GH-2:0], alu_o_taken};
                    pc  <= alu_o_rp;
                end
            end
        end
    end

    // ======================= observation ====================================
    assign {af, of, cf, pf, zf} = aflags;
    assign pc_out        = pc;
    assign retire_valid  = c_fire;
    assign retire_pc     = rob_pc[head];
    assign retire_instr  = rob_instr[head];
    assign retire_fused  = rob_fused[head];
    assign retire_instr2 = rob_bi[head];
    assign halted        = halted_r | (c_ok & rob_halt[head]);
    assign ex_valid      = (count != 0);
    assign dbg_fwd       = cdb_v;
    assign dbg_flush     = rec;
endmodule
