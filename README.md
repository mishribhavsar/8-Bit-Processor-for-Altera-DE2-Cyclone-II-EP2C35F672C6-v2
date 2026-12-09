# 8-Bit RISC Processor: Single-Cycle, Pipelined and Out-of-Order

[![verification](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6/actions/workflows/ci.yml/badge.svg)](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6/actions/workflows/ci.yml)

An 8-bit RISC processor in Verilog HDL, built as three microarchitectures of one ISA. The three cores run side by side on an Altera DE2 board.

| Core | File | What it is |
|---|---|---|
| Single-cycle | `rtl/processor.v` | CPI = 1, combinational MUL/DIV |
| 3-stage pipeline | `rtl/processor_pipe.v` | IF / ID / EX, forwarding, early JMP resolution, branch flush, stall on the multi-cycle MUL/DIV unit |
| Out-of-order (v4) | `rtl/processor_ooo.v` | Tomasulo + reorder buffer with FLAGS renaming, 2-wide fetch with a tournament branch predictor, macro-op fusion, mispredict recovery at execute from RAT checkpoints, store-to-load forwarding, age-matrix scheduling |

The previous out-of-order core (v3) is kept unchanged in `rtl/v3/` as the baseline.

## What v4 is about

v3 beat the in-order pipeline on multiply-bound loops. When I added realistic kernels (sorting, counting, a histogram), it lost: it needed more cycles than the pipeline on 4 of 8 benchmarks. And after place and route it ran at 38.3 MHz against the pipeline's 69.9 MHz. In real run time it was 0.60x the speed of the pipeline (geomean), so the "faster" core was the slower one.

v4 fixes both halves of that:
- **Fewer cycles.** Each idea comes from a paper and is a parameter, so I could measure it on its own (section *Ablation*):
  - macro-op fusion of a flag-setting ALU op with the following BEQ/BNE, so the single-issue core retires up to 2 instructions per cycle;
  - branch prediction at fetch with a McFarling tournament predictor (bimodal + gshare + chooser);
  - recovery from a mispredict when the branch executes, using a RAT checkpoint per branch (as in the MIPS R10000);
  - memory disambiguation: store addresses are tracked early, loads bypass stores to other addresses and take forwarded data from a matching one.
- **A faster clock.** I placed and routed every version, found the critical path, fixed it and repeated: from 31 MHz for the first v4 version to 65.8 MHz (see *Timing closure*).

| | v3 | v4 |
|---|---|---|
| Cycles vs in-order pipeline (geomean, 8 benchmarks) | 1.09x | 1.39x |
| Fmax (Lattice ECP5, median of 3 seeds) | 38.3 MHz | 65.8 MHz |
| Run time vs in-order pipeline (geomean) | 0.60x | 1.30x |
| Benchmarks faster than the pipeline in run time | 0 of 8 | 6 of 8 |

![Speed-up over the pipeline](docs/images/speedup.png)

Every result in this README is checked against an instruction-level reference model: the output port, all four registers and the whole data RAM must match after every run.

## Results

### Benchmarks

| Benchmark | What it stresses |
|---|---|
| `sort` | bubble sort of 20 bytes: data-dependent swap branch, a load right after a store to the same address |
| `count_gt` | count bytes ≥ 64: a branch that is taken half the time with no pattern |
| `hist` | 8-bin histogram: read-modify-write of the same RAM bytes |
| `scale` | `b[i] = 3 * a[i] + b[i-1]`: a MUL and a store every iteration |
| `pattern` | a branch that repeats every 4 iterations (predictor microbenchmark) |
| `alu_loop` | sum 1..N with a table (no MUL/DIV) |
| `mul_loop` | latency-bound MUL loop |
| `muldiv_mix` | MUL and DIV every iteration |

The data for `sort`, `count_gt` and `hist` comes from a pseudo-random generator inside each program, so every core sees the same data.

| Benchmark | Instructions | Pipeline cycles | v3 cycles | v4 cycles | v4 IPC | v4 vs pipeline: cycles | v4 vs pipeline: run time |
|---|---|---|---|---|---|---|---|
| `sort` | 2835 | 3428 | 4384 | 3367 | 0.84 | 1.02x | 0.96x |
| `count_gt` | 1362 | 1650 | 1680 | 1406 | 0.97 | 1.17x | 1.10x |
| `hist` | 1687 | 1925 | 2068 | 1941 | 0.87 | 0.99x | 0.93x |
| `scale` | 647 | 1165 | 1023 | 821 | 0.79 | 1.42x | 1.34x |
| `pattern` | 729 | 1079 | 1213 | 548 | 1.33 | 1.97x | 1.85x |
| `alu_loop` | 507 | 707 | 616 | 418 | 1.21 | 1.69x | 1.59x |
| `mul_loop` | 598 | 1687 | 1007 | 1002 | 0.60 | 1.68x | 1.58x |
| `muldiv_mix` | 895 | 2875 | 1997 | 1992 | 0.45 | 1.44x | 1.36x |
| geomean | | | | | | 1.39x | 1.30x |

Run time = cycles / Fmax, with each core's own median Fmax. v4 is faster than the pipeline in run time on 6 of 8 benchmarks. It still loses on `sort` (by 4%) and `hist` (by 7%). Those two kernels are mostly loads and stores to the same few bytes, where the out-of-order core saves few cycles, and its clock is 6% slower than the pipeline's.

### Where the cycles go (top-down)

`tb_bench` classifies every dispatch slot of the out-of-order core, following Yasin's top-down method (ISPASS 2014): retiring, bad speculation (squashed work and recovery), frontend (fetch queue empty), or backend (ROB or RS full, split by the instruction at the ROB head). The slots add up to the cycle count exactly, and the testbench checks that.

![Top-down breakdown](docs/images/topdown.png)

- `pattern`: bad speculation falls from 40% of the slots to 3%. The tournament predictor learns the period-4 branch that static BTFN gets wrong a quarter of the time.
- `sort`: bad speculation is the biggest loss left (16%). The swap branch depends on the data.
- `mul_loop`, `muldiv_mix`: 40–50% of the slots wait on the MUL/DIV unit. This is the limit now, and a faster multiplier is the next step.
- Frontend stalls are almost zero: predicted-taken branches redirect fetch in the same cycle.

### Ablation

Each row changes one parameter of v4 and reruns every benchmark (`sim/run_bench.sh`). Area is core logic only, without the instruction ROM and data RAM (`synth/area.sh`).

| Configuration | Cycles vs v4 (geomean) | LUT4 | FF | Fmax (MHz, median of 3 seeds) |
|---|---|---|---|---|
| v4 (all on) | +0.0% | 5076 | 1426 | 65.8 |
| no flag renaming | +62.9% | 4795 | 1426 | - |
| no fusion | +13.7% | 5044 | 1410 | - |
| static BTFN | +5.7% | 3924 | 990 | - |
| bimodal only | +1.9% | 4061 | 1140 | - |
| gshare only | +0.8% | 4427 | 1164 | - |
| recover at commit | +1.3% | 4929 | 1408 | - |
| loads wait for older stores | +5.5% | 4249 | 1418 | 65.7 |
| 1-stage load/store unit | -2.7% | 5158 | 1397 | 46.8 |
| ROB 4 | +29.8% | 4160 | 1311 | - |
| ROB 16 | -5.4% | 6858 | 1677 | - |
| ROB 32 | -5.6% | 9847 | 2144 | - |

![Ablation](docs/images/ablation.png)

What I take from it:
- Flag renaming is still the foundation. Without it the core is slower than the pipeline on 6 of 8 benchmarks.
- Fusion is the biggest v4 gain. It is also the only way a 1-wide core gets above 1 instruction per cycle (`alu_loop` 1.21, `pattern` 1.33).
- No single predictor wins everywhere. Bimodal beats gshare on `sort` and `count_gt` (data-dependent branches), and gshare wins on `pattern`. The tournament is best or within 2 mispredicts of the best on every benchmark ([details](docs/ooo_design.md#6-branch-prediction-and-recovery)).
- Recovery at execute helps less than I expected (1.3%). With an 8-entry ROB a mispredicted branch reaches the head soon anyway.
- A 1-stage load/store unit needs 2.7% fewer cycles, but the 2-stage unit raises Fmax from 46.8 to 65.8 MHz (+41%).
- Memory disambiguation saves 5.5% of the cycles and, since its check is registered, costs no clock (65.7 MHz without it, 65.8 with it).
- ROB 16 needs 5.4% fewer cycles for 35% more logic. ROB 32 adds almost nothing. 8 entries is the efficient point for this core.

### Timing closure

Cycles are only half of performance. I placed and routed every core with the open-source flow (Yosys + nextpnr) on a Lattice ECP5-45F. Its basic cell, a 4-input LUT + flip-flop, is the same as a Cyclone II logic element, so the comparison between the cores should be similar there, but the absolute MHz will differ on the DE2. The single-cycle core also uses one DSP multiplier block. `quartus/` has the project to get the Cyclone II numbers.

| Core | LUT4 | FF | Fmax (MHz) | seeds |
|---|---|---|---|---|
| single-cycle | 276 | 45 | 29.9 | 3 |
| 3-stage pipeline | 565 | 198 | 69.9 | 3 |
| out-of-order v3 | 1948 | 711 | 38.3 | 3 |
| out-of-order v4 | 5076 | 1426 | 65.8 | 3 |

Steps that took v4 from 31.0 MHz to 62.9 MHz (seed 1):

| Change | Critical path it removed | Fmax |
|---|---|---|
| v4 features, first version | — | 31.0 MHz |
| load/store unit split into 2 stages | pick load → address → 254-byte RAM read → forward | 38.2 MHz |
| check older stores per ROB slot, in parallel | scan older stores in age order | 44.4 MHz |
| mispredict decided in the ALU stage and registered | CDB arbitration → ROB lookup → recovery | 46.2 MHz |
| age-matrix pick in all reservation stations (Sassone et al., ISCA 2007) | oldest-ready pick by subtracting ROB ages | 51.5 MHz |
| commit-time flush logic removed when `EARLY = 1` | commit → flush → recovery muxes | 57.2 MHz |
| older-store check registered, the pick uses last cycle's result | older-store scan → pick → address (in some placements) | 62.9 MHz |

Over 3 seeds the last step took the median from 55.5 to 65.8 MHz (+19%). It costs one cycle when a load's address becomes ready, which is up to 5% more cycles on `sort` and `hist`. The 2-stage load/store unit and this step are the only ones that changed cycle counts. What is left is the core loop of any out-of-order machine: wake-up → pick → ALU → flags, in one cycle. Splitting that loop is the next step to pass the pipeline's clock.

## Instruction set

```
R-type   [15:11] opcode | [10:9] Rd | [8:7] Rs | [6:0] 0
I-type   [15:11] opcode | [10:9] Rd | [8]   0  | [7:0] imm8
```

| Opcode | Instruction | Operation | Flags |
|---|---|---|---|
| 00 | `ADD Rd, Rs` | Rd ← Rd + Rs | Z P C O A |
| 01 | `SUB Rd, Rs` | Rd ← Rd − Rs | Z P C(borrow) O A |
| 02–04 | `AND` / `OR` / `XOR Rd, Rs` | bitwise | Z P, C=O=A=0 |
| 05 | `NOT Rd` | Rd ← ~Rd | Z P, C=O=A=0 |
| 06 | `CMP Rd, Rs` | flags ← Rd − Rs | Z P C O A |
| 07 / 08 | `LSL` / `LSR Rd` | shift by 1 | Z P C O |
| 09 / 0A | `ROR` / `ROL Rd` | rotate by 1 | Z P C |
| 0B / 0C | `INC` / `DEC Rd` | ± 1 | Z P C O A |
| 0D | `MUL Rd, Rs` | Rd ← low byte of Rd × Rs | Z P, C=O=(high byte ≠ 0) |
| 0E | `DIV Rd, Rs` | Rd ← Rd / Rs | Z P, O=1 on ÷0 (Rd ← 0) |
| 0F | `NOP` | — | — |
| 10 | `LDI Rd, imm` | Rd ← imm | — |
| 11 / 12 | `LD` / `ST Rd, [addr]` | Rd ↔ M[addr] | — |
| 13 / 14 | `LDR` / `STR Rd, [Rs]` | Rd ↔ M[Rs] | — |
| 15 | `JMP addr` | PC ← addr | — |
| 16 / 17 | `BEQ` / `BNE addr` | branch on ZF | — |
| 18 | `HLT` | stop until reset | — |

**Memory map:**
- `00–FD`: RAM.
- `FE`: output port (LEDs).
- `FF`: input port (switches).

**Reset** clears PC, registers, flags, RAM and the output port.

## Microarchitectures

### Single-cycle
Fetch, decode, operand read, ALU or memory, write-back and next PC all happen in one clock.

### 3-stage pipeline

| Hazard | Handling | Cost |
|---|---|---|
| RAW (register, incl. load-use) | EX → ID bypass, only for registers the instruction reads | 0 |
| Flags (`CMP` → `BEQ`) | flags written at the end of EX, read by the branch a cycle later | 0 |
| `JMP` | resolved in ID, squash IF | 1 bubble |
| `BEQ`/`BNE` taken | predicted not-taken, resolved in EX, squash IF + ID | 2 bubbles |
| `MUL`/`DIV` | 9-cycle unit, whole pipeline stalls | 8 stall cycles |

### Out-of-order (v4)

![Out-of-order core](docs/images/ooo_block_diagram.png)

Blue blocks are new in v4. In short:
- **Fetch:** 2 instructions per cycle from a 2-port ROM into a 4-entry fetch queue. JMP and BEQ/BNE are predicted in the fetch cycle, so a correctly predicted taken branch costs no bubble.
- **Predictor:** bimodal and gshare tables plus a chooser (3 x 64 x 2-bit counters, 6-bit history), trained at commit. The history is repaired after a mispredict.
- **Decode and rename:** a flag-setting ALU op followed by BEQ/BNE becomes one entry. The RAT renames R0–R3 and FLAGS. Every branch saves a RAT checkpoint.
- **Issue:** 3 reservation stations (ALU 4, MUL/DIV 2, load/store 4). Each picks its oldest ready entry with an age matrix.
- **Load/store:** 2 stages. A load checks every older store in parallel. It waits for unknown addresses, takes forwarded data from one matching store, and otherwise reads RAM.
- **Recovery:** a mispredicted branch restores its RAT checkpoint, squashes everything younger and refetches as soon as it executes. Older instructions keep going.
- **Commit:** in order, 1 entry per cycle. A fused entry retires 2 instructions.

`docs/ooo_design.md` explains each part, walks through a cycle-by-cycle trace, and lists the design choices and limits.

| Parameter | Default | Off / other values |
|---|---|---|
| `FLAG_RENAME` | 1 | 0: branches wait for all older flag-setters |
| `FUSE` | 1 | 0: no fusion |
| `BPRED` | 3 (tournament) | 0 static BTFN, 1 bimodal, 2 gshare |
| `EARLY` | 1 | 0: recover at commit (v3 behaviour) |
| `MEMDEP` | 1 | 0: loads wait for every older store to commit (v3 behaviour) |
| `LSPIPE` | 1 | 0: 1-stage load/store unit |
| `ROB` | 8 | any power of 2 ≥ 4 |

## Verification

Run `./sim/run_iverilog.sh` (about 3 minutes) for the regression, and `./sim/run_iverilog.sh --all` to add every out-of-order configuration. GitHub Actions runs both on every push (badge at the top). In ModelSim: `do run_modelsim.do` from `sim/`.

| Testbench | What it checks |
|---|---|
| `tb_alu` | All 16 ops × 256 × 256 (1,048,576 vectors), result + 5 flags |
| `tb_muldiv` | All 2 ops × 256 × 256 (131,072 operations), result + flags + exact latency |
| `tb_cpu` (×3 cores) | The reference model steps on every retired instruction (both halves of a fused pair). It checks PC, instruction, registers, flags, output port, the stored byte, and all of RAM after each program. A liveness check catches deadlocks. Programs: demo, directed hazard program, 300 uniform random programs, 600 biased random programs (short loops, fusable pairs, aliasing loads and stores) and 400 template stress programs (`tools/gen_stress.py`: store addresses, store data and load addresses that arrive late, slow ops at the ROB head, wrong-path loads). All run with random clock enable and resets. About 0.8–1 million checks per core. |
| `tb_cpu` invariants (out-of-order) | After every clock edge (`tb/ooo_invariants.vh`): every tag held by an RS, a unit or the MUL/DIV unit is in flight and not yet complete, no tag is held twice, each RAT entry points at the youngest in-flight writer, the age matrices match ROB order |
| `run_matrix.sh` | `tb_cpu` on 11 more out-of-order configurations (every feature off in turn, every predictor, ROB 4 and 16, the v3-like setting) |
| `tb_bench` (`run_bench.sh`) | All cores on 8 benchmarks, 14 out-of-order configurations plus v3. Output port, registers and all of RAM must match the model, and the top-down slots must add up to the cycle count. |
| `tb_de2_top` | Board wrapper: 7-segment readback in step mode, all cores reach HLT with LEDR = 0x37 |

**Fault injection** (`sim/run_mutations.py`). The script plants one bug at a time in a copy of the out-of-order core and checks that `tb_cpu` fails. 16 of 16 mutants are caught, for example:
- a load forwarded from the wrong one of two matching stores, or passing a store whose address is not known yet;
- a registered store check computed before the load's own address was ready;
- a RAT checkpoint restored without checking which producers already committed;
- younger instructions not squashed in an RS, the MUL/DIV unit, or either load/store stage;
- a fused BEQ/BNE with the wrong polarity, or MUL fused with a branch;
- an age matrix that is not updated when an entry is added.

Two of these did not show up in the final architectural state of any test program: a stale load result left in the load/store pipe (it needs four events to line up within 3 cycles), and a wrong age matrix (which only changes the issue order). The invariant checker catches both the cycle they happen. End-state comparison alone missed them, which is why I added it. The store-check mutant first survived too, so I added a stress template for it (a store whose data comes from a MUL, then a load whose address comes from another load).

From v3, the pipeline was also checked against its own injected faults (missing bypass, no branch flush, no JMP squash, no MUL/DIV stall).

## Running on the DE2 board

1. **Open the project.** In Quartus II 13.0 SP1, open `quartus/processor.qpf`. The top level is `de2_top`, and all 106 pins are assigned.
2. **Compile.** Choose Processing → Start Compilation. Then check that TimeQuest reports no negative slack. (The cores only change state on the step enable, so `de2_top.sdc` gives their paths 4 clock periods.) The open-source flow puts the whole board design, three cores and their memories, at about 10.7k LUT4s and 7.9k flip-flops, so it should fit the EP2C35's 33,216 logic elements with room to spare. The Quartus fitter report gives the exact Cyclone II numbers.
3. **Prepare the board.** Set the RUN/PROG switch to **RUN**. Connect the USB-Blaster port.
4. **Program the FPGA.** Open Tools → Programmer, select `output_files/processor.sof` in JTAG mode, and click Start.

| Control | Function |
|---|---|
| KEY[0] | reset |
| KEY[1] | one clock step (all cores) |
| SW[17] | 0 = step, 1 = run (~2 clocks/s) |
| SW[16:15] | displayed core: 00 single-cycle, 01 pipeline, 1x out-of-order |
| SW[14:13] | register on HEX1-0 |
| SW[7:0] | input port |

| Display | Shows |
|---|---|
| HEX7-6 | PC |
| HEX5-2 | last-stage instruction / ROB head (`----` if empty) |
| LEDR[7:0] | output port |
| LEDR[17] | HLT |
| LEDG[0..4] | ZF PF CF OF AF |
| LEDG[5] | forward / CDB |
| LEDG[6] | flush |

**Demo:** set SW[7:0] = 10, press KEY[0], then set SW[17] = 1. All three cores finish with LEDR = 0x37 (55).

## Version history

- **v4:**
  - Out-of-order core: 2-wide fetch with a fetch queue, prediction at fetch (static, bimodal, gshare or tournament), macro-op fusion of ALU op + BEQ/BNE, mispredict recovery at execute from RAT checkpoints, early store addresses with store-to-load forwarding, 2-stage load/store unit, age-matrix scheduling. Every feature is a parameter.
  - Timing closure on a Lattice ECP5 with Yosys + nextpnr (`synth/`).
  - New benchmarks (`sort`, `count_gt`, `hist`, `scale`, `pattern`), top-down slot accounting, ablation of every feature, ROB-size sweep.
  - Verification: biased random and template stress programs, per-cycle invariant checks, fault injection (`run_mutations.py`), all configurations (`run_matrix.sh`), GitHub Actions.
  - `tools/isasim.py` (Python ISA simulator), `tools/gen_stress.py`, `tools/plot_results.py`, `tools/make_tables.py`.
  - The v3 core is kept in `rtl/v3/` as the baseline.
- **v3.1:**
  - `ALU` parameter `MULDIV`; the pipeline and out-of-order cores build their ALU without the unused combinational MUL/DIV.
  - Figures in `docs/images/`: out-of-order block diagram (Graphviz source included), CPI chart, GTKWave trace of `mul_loop` (replaced in v4).
- **v3:**
  - Out-of-order core (Tomasulo + ROB + flag renaming, BTFN prediction).
  - Iterative MUL/DIV unit; the pipeline stalls on it.
  - Benchmark suite with CPI comparison and the flag-renaming ablation.
  - Board runs all three cores.
- **v2:**
  - 16-bit ISA with load/store, branches, HLT and memory-mapped I/O.
  - 3-stage pipeline with forwarding and flushing.
  - Instruction-level reference model and random-program verification.
- **v1:**
  - Fixed bugs in my original single-cycle lab design: register file wired in; edge-triggered clocking; current-opcode decode; rotate, AF and CMP fixes.
  - Self-checking testbenches and DE2 pin assignments.

## References

- R. M. Tomasulo, "An Efficient Algorithm for Exploiting Multiple Arithmetic Units," *IBM J. Research and Development*, 1967.
- J. E. Smith and A. R. Pleszkun, "Implementation of Precise Interrupts in Pipelined Processors," ISCA 1985.
- S. McFarling, "Combining Branch Predictors," DEC WRL Technical Note TN-36, 1993.
- K. C. Yeager, "The MIPS R10000 Superscalar Microprocessor," *IEEE Micro*, 1996.
- G. Z. Chrysos and J. S. Emer, "Memory Dependence Prediction using Store Sets," ISCA 1998.
- P. G. Sassone, J. Rupley II, E. Brekelbaum, G. H. Loh and B. Black, "Matrix Scheduler Reloaded," ISCA 2007.
- K. Aasaraai and A. Moshovos, "Towards a Viable Out-of-Order Soft Core: Copy-Free, Checkpointed Register Renaming," FPL 2009.
- A. Yasin, "A Top-Down Method for Performance Analysis and Counters Architecture," ISPASS 2014.
- C. Celio, P. Dabbelt, D. A. Patterson and K. Asanović, "The Renewed Case for the Reduced Instruction Set Computer: Avoiding ISA Bloat with Macro-Op Fusion for RISC-V," arXiv:1607.02318, 2016.
