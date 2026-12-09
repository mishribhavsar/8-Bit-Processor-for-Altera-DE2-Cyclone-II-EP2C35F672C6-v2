#!/usr/bin/env python3
"""run_mutations.py -- fault injection for the out-of-order core.

Each mutant plants one bug in a copy of rtl/processor_ooo.v and runs tb_cpu
(biased random + template stress programs, invariant checks). A mutant is
"killed" when the testbench reports FAIL. Every mutant here must be killed.

usage: python3 run_mutations.py [-j jobs]
"""
import concurrent.futures as cf
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "rtl", "processor_ooo.v")

MUTANTS = {
    # memory disambiguation / forwarding
    "forward from two matching stores": ("!(l_unk || l_two || (l_h && !l_hrdy))", "!(l_unk || (l_h && !l_hrdy))"),
    "load passes an unknown store address": ("if (o && (MEMDEP == 0 || !rob_sa_v[e]))", "if (o && (MEMDEP == 0))"),
    "forward a store to the input port": ("&& l_a != 8'hFF) begin", ") begin"),
    "forward before store data is ready": ("!(l_unk || l_two || (l_h && !l_hrdy))", "!(l_unk || l_two)"),
    "STR address assumed known at dispatch": ("(d_op == OP_STR && sb_r)", "(d_op == OP_STR)"),
    "store check done before the load address is ready": ("rl_ok[i]  = rl_busy[i] && rl_ar[i] && rl_br[i] &&", "rl_ok[i]  = rl_busy[i] &&"),
    # recovery at execute
    "RAT restored without in-flight check": ("rs_busy[r] = ck_busy[er_tag][r] && (age(ck_t, head_n) <= age(er_tag, head_n));",
                                             "rs_busy[r] = ck_busy[er_tag][r];"),
    "younger ALU RS entries not squashed": ("if (age(ra_tag[i], head) > er_age) ra_busy[i] <= 1'b0;", ""),
    "younger MUL/DIV not killed": (".flush(flush | md_kill)", ".flush(flush)"),
    "younger load result not killed": ("if (ls_o_v && age(ls_o_tag, head) > er_age) ls_o_v <= 1'b0;", ""),
    "younger load in RAM stage not killed": ("if (ls_m_v && age(ls_m_tag, head) > er_age) ls_m_v <= 1'b0;", ""),
    "ROB count wrong after recovery": ("count <= {1'b0, er_age} + {{TW{1'b0}}, 1'b1} - {{TW{1'b0}}, c_fire};",
                                       "count <= {1'b0, er_age} + {{TW{1'b0}}, 1'b1};"),
    # fusion
    "fused BEQ/BNE polarity swapped": ("(ra_fe[ra_sel] ? x_zf : ~x_zf)", "(ra_fe[ra_sel] ? ~x_zf : x_zf)"),
    "MUL/DIV fused with a branch": ("d_is_alu && !d_is_br && d_flag_write && n_br", "!d_is_br && d_flag_write && n_br"),
    # scheduler
    "age matrix not updated for new entry": ("(ra_old[i] & ~(4'b0001 << ra_free))", "ra_old[i]"),
    # renaming (carried over from v3)
    "RAT freed without tag check": ("if (rob_wr_reg[head] && rat_busy[rob_rd[head]] && rat_tag[rob_rd[head]] == head)",
                                    "if (rob_wr_reg[head] && rat_busy[rob_rd[head]])"),
}

RTL = " ".join(os.path.join(HERE, "..", "rtl", f) for f in
               "ALU.v pc.v muldiv.v Controlunit.v Register.v memory.v data_mem.v".split())


def run(item):
    name, (a, b) = item
    src = open(SRC).read()
    if src.count(a) != 1:
        return name, "MUTANT DOES NOT APPLY"
    d = tempfile.mkdtemp()
    open(os.path.join(d, "ooo.v"), "w").write(src.replace(a, b))
    cmd = (f"iverilog -g2005 -I../tb -DOOO -DONLY_BIASED -o {d}/t.vvp {RTL} {d}/ooo.v ../tb/tb_cpu.v"
           f" && timeout 1200 vvp -n {d}/t.vvp")
    out = subprocess.run(cmd, shell=True, capture_output=True, text=True, cwd=HERE).stdout
    res = [l for l in out.splitlines() if "tb_cpu [" in l]
    first = next((l.strip() for l in out.splitlines() if "ERROR" in l or "INVARIANT" in l), "")
    if res and "FAIL" in res[-1]:
        return name, "killed   " + first[:80]
    return name, "SURVIVED" if res else "NO RESULT (timeout)"


def main():
    jobs = int(sys.argv[sys.argv.index("-j") + 1]) if "-j" in sys.argv else os.cpu_count()
    if not os.path.exists(os.path.join(HERE, "stress.hex")):
        subprocess.run("python3 ../tools/gen_stress.py stress.hex 400 1", shell=True, cwd=HERE, check=True)
    killed = 0
    with cf.ThreadPoolExecutor(jobs) as ex:
        for name, res in ex.map(run, MUTANTS.items()):
            print(f"{name:42s} {res}")
            killed += res.startswith("killed")
    print(f"\n{killed} / {len(MUTANTS)} mutants killed")
    sys.exit(0 if killed == len(MUTANTS) else 1)


if __name__ == "__main__":
    main()
