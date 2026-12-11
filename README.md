# 8-Bit RISC Processor v2: Single-Cycle, Pipelined and Out-of-Order

[![verification](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6-v2/actions/workflows/ci.yml/badge.svg)](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6-v2/actions/workflows/ci.yml)

This repository continues [8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6). The earlier repository stays as it was. This one keeps its full history and adds a new out-of-order core (v4) on top.

The processor is an 8-bit RISC design in Verilog HDL built as three microarchitectures of one ISA. The three cores run side by side on an Altera DE2 board.

| Core | File | Description |
|---|---|---|
| Single-cycle | `rtl/processor.v` | CPI of 1 with a combinational MUL/DIV |
| 3-stage pipeline | `rtl/processor_pipe.v` | IF, ID and EX stages with forwarding and branch flush. It stalls on the multi-cycle MUL/DIV unit |
| Out-of-order v4 | `rtl/processor_ooo.v` | Tomasulo with a reorder buffer and FLAGS renaming. It adds a tournament branch predictor, fusion of compare and branch, branch recovery at execute and store-to-load forwarding |

The earlier out-of-order core (v3) is kept unchanged in `rtl/v3/` as the baseline.

## Headline result

All numbers come from `tb_bench`. It runs the three cores on the same programs and checks every core against an instruction level reference model. The output port, all four registers and the whole data RAM must match after every run.

Over 8 benchmarks the v4 out-of-order core needs 1.39x fewer cycles than the 3-stage pipeline. The v3 core needed 1.09x fewer. v3 needed more cycles than the pipeline on 4 of the 8 benchmarks and v4 needs fewer on 7 of 8.

| | v3 | v4 |
|---|---|---|
| Cycles vs the pipeline (geomean of 8 benchmarks) | 1.09x fewer | 1.39x fewer |
| Highest IPC on one benchmark | 0.82 | 1.33 |
| Benchmarks with fewer cycles than the pipeline | 4 of 8 | 7 of 8 |

![Speed-up over the pipeline](docs/images/speedup.png)

The right side of this figure uses clock speeds from a Lattice FPGA. The section on timing explains where those come from.

## What v4 adds

Each change below is a parameter of the core. So it can be switched off and measured on its own (see the ablation table).

1. Fusion. A loop usually ends with CMP and then BEQ or BNE. v4 merges a flag setting ALU instruction and the branch right after it into one entry. The pair executes in one ALU cycle and retires in one cycle. The core dispatches and commits one entry per cycle, so fusion is the only way it can finish more than one instruction per cycle.
2. Branch prediction at fetch. v4 fetches two instructions per cycle and predicts JMP, BEQ and BNE in the fetch cycle. A correct guess costs no bubble. The predictor is a McFarling tournament. One table learns each branch's usual direction. A second table learns patterns from recent branch history. A small chooser learns which of the two to trust for each branch.
3. Recovery at execute. Every branch saves a copy of the rename table when it is dispatched. When the branch executes and the guess was wrong, the core restores that copy and removes only the younger instructions. Older instructions keep running. v3 waited until the branch reached the head of the reorder buffer.
4. Memory disambiguation. Each store records its address in the reorder buffer as soon as the address is known. A load compares its address with every older store. If an older store address is still unknown the load waits. If no older store matches the load reads memory. If one store matches the load takes that store's data directly. This is store-to-load forwarding and it handles RAW hazards through memory. v3 made every load wait until all older stores had committed.

## Results

### Benchmarks

| Benchmark | What it tests |
|---|---|
| `sort` | Bubble sort of 20 bytes with a data dependent swap branch |
| `count_gt` | Counts bytes of 64 or more with a branch that has no pattern |
| `hist` | 8-bin histogram that reads and writes the same RAM bytes |
| `scale` | `b[i] = 3 * a[i] + b[i-1]` with a MUL and a store in every iteration |
| `pattern` | A branch that repeats every 4 iterations to test the predictor |
| `alu_loop` | Sum of 1 to N with a table and no MUL/DIV |
| `mul_loop` | A loop limited by MUL latency |
| `muldiv_mix` | MUL and DIV in every iteration |

`sort`, `count_gt` and `hist` make their own data with a pseudo random generator inside the program. So every core sees the same data.

| Benchmark | Instructions | Pipeline cycles | v3 cycles | v4 cycles | v4 IPC | Cycles vs pipeline |
|---|---|---|---|---|---|---|
| `sort` | 2835 | 3428 | 4384 | 3367 | 0.84 | 1.02x fewer |
| `count_gt` | 1362 | 1650 | 1680 | 1406 | 0.97 | 1.17x fewer |
| `hist` | 1687 | 1925 | 2068 | 1941 | 0.87 | 0.99x |
| `scale` | 647 | 1165 | 1023 | 821 | 0.79 | 1.42x fewer |
| `pattern` | 729 | 1079 | 1213 | 548 | 1.33 | 1.97x fewer |
| `alu_loop` | 507 | 707 | 616 | 418 | 1.21 | 1.69x fewer |
| `mul_loop` | 598 | 1687 | 1007 | 1002 | 0.60 | 1.68x fewer |
| `muldiv_mix` | 895 | 2875 | 1997 | 1992 | 0.45 | 1.44x fewer |
| geomean | | | | | | 1.39x fewer |

`hist` is the one benchmark where v4 is not ahead of the pipeline. It is a chain of read and write operations on the same few bytes. So there is little independent work for the out-of-order core to reorder.

### Where the cycles go

`tb_bench` sorts every dispatch slot of the out-of-order core into one of four groups. This follows the top-down method by Yasin (ISPASS 2014). The groups are retiring work, bad speculation, an empty fetch queue (frontend) and a full ROB or reservation station (backend). The slots add up to the cycle count exactly and the testbench checks this.

![Top-down breakdown](docs/images/topdown.png)

- On `pattern` the slots lost to bad speculation drop from 40% to 3%. The tournament predictor learns the period 4 branch.
- On `sort` bad speculation is still the largest loss at 16% because the swap branch depends on the data.
- On `mul_loop` and `muldiv_mix` 40 to 50% of the slots wait for the MUL/DIV unit. That unit is now the limit.
- Frontend stalls are close to zero because predicted taken branches redirect fetch in the same cycle.

### Ablation

Each row changes one parameter of v4 and runs all 8 benchmarks again with `sim/run_bench.sh`.

| Configuration | Cycles vs v4 (geomean) |
|---|---|
| v4 with every feature on | baseline |
| No FLAGS renaming | 62.9% more |
| No fusion | 13.7% more |
| Static BTFN prediction | 5.7% more |
| Bimodal predictor only | 1.9% more |
| Gshare predictor only | 0.8% more |
| Recovery at commit | 1.3% more |
| Loads wait for older stores | 5.5% more |
| 1-stage load/store unit | 2.7% fewer |
| ROB with 4 entries | 29.8% more |
| ROB with 16 entries | 5.4% fewer |
| ROB with 32 entries | 5.6% fewer |

![Ablation](docs/images/ablation.png)

- FLAGS renaming is still the most important feature. Without it the core needs more cycles than the pipeline on 6 of 8 benchmarks.
- Fusion gives the largest gain of the new features.
- No single predictor wins on every benchmark. Bimodal does better on `sort` and `count_gt` where the branches depend on data. Gshare does better on `pattern`. The tournament is the best or within 2 mispredicts of the best on all of them.
- Recovery at execute helps only 1.3%. With an 8-entry ROB a wrong branch reaches the head quickly anyway.
- A 16-entry ROB saves 5.4% of cycles. A 32-entry ROB adds almost nothing more. So 8 entries is kept as the default.

### Timing on a Lattice FPGA

Quartus was not available in the environment used for this work. So the area and Fmax numbers below come from Yosys and nextpnr. These are open source tools that do synthesis and place and route like Quartus. They target a Lattice ECP5-45F and not the Cyclone II on the DE2. The basic cell of both chips is a 4-input LUT with a flip-flop. So the comparison between the cores should be similar on the Cyclone II but the MHz values will be different. The scripts are in `synth/` and the Quartus project in `quartus/` gives the Cyclone II numbers.

| Core | LUT4 | FF | Fmax (median of 3 seeds) |
|---|---|---|---|
| Single-cycle | 276 | 45 | 29.9 MHz |
| 3-stage pipeline | 565 | 198 | 69.9 MHz |
| Out-of-order v3 | 1948 | 711 | 38.3 MHz |
| Out-of-order v4 | 5076 | 1426 | 65.8 MHz |

The area is core logic only without the instruction ROM and data RAM. The single-cycle core also uses one DSP multiplier block.

The first version of v4 ran at 31 MHz. The slowest path was fixed step by step:

| Change | Path it removed | Fmax (seed 1) |
|---|---|---|
| First version of v4 | | 31.0 MHz |
| Load/store unit split into 2 stages | Load pick to address to RAM read to forwarding | 38.2 MHz |
| Older stores checked per ROB slot in parallel | Store scan in age order | 44.4 MHz |
| Mispredict decided in the ALU stage | CDB arbitration to ROB lookup to recovery | 46.2 MHz |
| Age matrix in every reservation station | Oldest ready pick by subtracting ROB ages | 51.5 MHz |
| Commit flush logic removed when recovery is at execute | Commit to flush to recovery | 57.2 MHz |
| Store check registered and used one cycle later | Store scan to pick to address | 62.9 MHz |

An age matrix (Sassone et al., ISCA 2007) keeps one bit per pair of entries that says which one is older. The oldest ready entry is then the ready entry with no older ready entry. This is one quick check instead of age arithmetic. Splitting the load/store unit costs 2.7% in cycles and raises Fmax from 46.8 to 65.8 MHz.

Run time is cycles divided by clock speed. With these Lattice clock speeds v4 runs 1.30x faster than the pipeline in run time and v3 ran at 0.60x. This run time result depends on the Lattice numbers. It should be measured again on the Cyclone II.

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
| 0F | `NOP` | none | none |
| 10 | `LDI Rd, imm` | Rd ← imm | none |
| 11 / 12 | `LD` / `ST Rd, [addr]` | Rd ↔ M[addr] | none |
| 13 / 14 | `LDR` / `STR Rd, [Rs]` | Rd ↔ M[Rs] | none |
| 15 | `JMP addr` | PC ← addr | none |
| 16 / 17 | `BEQ` / `BNE addr` | branch on ZF | none |
| 18 | `HLT` | stop until reset | none |

Addresses 00 to FD are RAM. FE is the output port wired to the LEDs and FF is the input port wired to the switches. Reset clears the PC, registers, flags, RAM and the output port.

## Microarchitectures

### Single-cycle

Fetch, decode, operand read, ALU or memory, write back and next PC all happen in one clock.

### 3-stage pipeline

| Hazard | Handling | Cost |
|---|---|---|
| RAW on registers including load use | EX to ID bypass for registers the instruction reads | 0 |
| Flags from CMP to BEQ | Flags are written at the end of EX and read by the branch a cycle later | 0 |
| `JMP` | Resolved in ID and IF is squashed | 1 bubble |
| Taken `BEQ`/`BNE` | Predicted not taken and resolved in EX with IF and ID squashed | 2 bubbles |
| `MUL`/`DIV` | 9-cycle unit and the whole pipeline stalls | 8 stall cycles |

### Out-of-order v4

![Out-of-order core](docs/images/ooo_block_diagram.png)

The blue blocks are new in v4.

- Fetch reads 2 instructions per cycle from a 2-port ROM into a 4-entry fetch queue.
- The predictor has bimodal and gshare tables with a chooser. There are 3 tables of 64 two-bit counters and 6 bits of history. They are trained at commit.
- Decode merges a flag setting ALU instruction with the BEQ or BNE after it. The RAT renames R0 to R3 and FLAGS. Every branch saves a copy of the RAT.
- There are 3 reservation stations with 4 ALU entries, 2 MUL/DIV entries and 4 load/store entries. Each picks its oldest ready entry with an age matrix.
- The load/store unit has 2 stages. A load checks every older store in parallel.
- Commit is in order with 1 entry per cycle. A fused entry retires 2 instructions.

`docs/ooo_design.md` explains each part with a cycle by cycle trace.

| Parameter | Default | Other values |
|---|---|---|
| `FLAG_RENAME` | 1 | 0 makes branches wait for all older flag setters |
| `FUSE` | 1 | 0 turns fusion off |
| `BPRED` | 3 (tournament) | 0 static BTFN, 1 bimodal, 2 gshare |
| `EARLY` | 1 | 0 recovers at commit like v3 |
| `MEMDEP` | 1 | 0 makes loads wait for older stores to commit like v3 |
| `LSPIPE` | 1 | 0 uses a 1-stage load/store unit |
| `ROB` | 8 | any power of 2 from 4 |

## Verification

`./sim/run_iverilog.sh` runs the regression in about 3 minutes. `./sim/run_iverilog.sh --all` also runs every out-of-order configuration. GitHub Actions runs both on every push. In ModelSim run `do run_modelsim.do` from `sim/`.

| Testbench | What it checks |
|---|---|
| `tb_alu` | All 16 ops for all 256 × 256 inputs (1,048,576 vectors) with result and 5 flags |
| `tb_muldiv` | Both ops for all 256 × 256 inputs (131,072 operations) with result, flags and exact latency |
| `tb_cpu` for each core | The reference model steps on every retired instruction and both halves of a fused pair. It checks PC, instruction, registers, flags, output port and the whole RAM. The programs are a demo, a hazard program and 1,300 random programs (300 uniform, 600 biased and 400 built from stress templates by `tools/gen_stress.py`). All run with random clock enable and resets |
| Invariant checks | After every clock edge `tb/ooo_invariants.vh` checks the internal state of the out-of-order core. Every held tag must be in flight. No tag can be held twice. Each RAT entry must point at the youngest writer. The age matrices must match the ROB order |
| `run_matrix.sh` | `tb_cpu` on 11 more out-of-order configurations |
| `tb_bench` | All cores on 8 benchmarks for 14 out-of-order configurations and v3 |
| `tb_de2_top` | Board wrapper in simulation with all cores reaching HLT and LEDR = 0x37 |

`sim/run_mutations.py` tests the testbench itself. It injects one design fault at a time into the out-of-order core and checks that `tb_cpu` fails. All 16 of 16 faults are detected. Examples are a load that skips an older store with an unknown address, a rename table restored without checking which producers already committed and a fused branch with the wrong polarity. Two of these faults never changed the final architectural state in any test program. Only the invariant checks catch them.

## Running on the DE2 board

1. Open the project. In Quartus II 13.0 SP1 open `quartus/processor.qpf`. The top level is `de2_top` and all 106 pins are assigned.
2. Compile with Processing then Start Compilation. Check that TimeQuest reports no negative slack. The cores only change state on the step enable so `de2_top.sdc` gives their paths 4 clock periods. The open source flow puts the whole board design at about 10.7k LUT4s and 7.9k flip-flops. This should fit the 33,216 logic elements of the EP2C35 and the Quartus fitter report gives the exact numbers.
3. Prepare the board. Set the RUN/PROG switch to RUN and connect the USB-Blaster port.
4. Program the FPGA. Open Tools then Programmer and select `output_files/processor.sof` in JTAG mode. Then click Start.

| Control | Function |
|---|---|
| KEY[0] | Reset |
| KEY[1] | One clock step for all cores |
| SW[17] | 0 for step mode and 1 for run mode at about 2 clocks per second |
| SW[16:15] | Displayed core with 00 for single-cycle, 01 for pipeline and 1x for out-of-order |
| SW[14:13] | Register shown on HEX1 and HEX0 |
| SW[7:0] | Input port |

| Display | Shows |
|---|---|
| HEX7 and HEX6 | PC |
| HEX5 to HEX2 | Last stage instruction or ROB head (`----` if empty) |
| LEDR[7:0] | Output port |
| LEDR[17] | HLT |
| LEDG[0] to LEDG[4] | ZF PF CF OF AF |
| LEDG[5] | Forward or CDB |
| LEDG[6] | Flush |

For the demo set SW[7:0] to 10 and press KEY[0]. Then set SW[17] to 1. All three cores finish with LEDR = 0x37 (55).

The v4 core has been tested with the board wrapper in simulation. It has not been run on the physical board yet.

## Version history

- v4 (this repository)
  - Out-of-order core with 2-wide fetch and prediction at fetch (static, bimodal, gshare or tournament). It adds fusion of an ALU instruction with the branch after it, recovery at execute from rename table copies, store-to-load forwarding, a 2-stage load/store unit and age matrix scheduling. Every feature is a parameter.
  - Area and Fmax on a Lattice ECP5 with Yosys and nextpnr (`synth/`).
  - New benchmarks `sort`, `count_gt`, `hist`, `scale` and `pattern` with top-down accounting, ablation of every feature and a ROB size sweep.
  - Biased random and template stress programs, invariant checks every cycle, fault injection with `run_mutations.py`, every configuration with `run_matrix.sh` and GitHub Actions.
  - `tools/isasim.py` (Python ISA simulator), `tools/gen_stress.py`, `tools/plot_results.py` and `tools/make_tables.py`.
  - The v3 core is kept in `rtl/v3/` as the baseline.
- v3.1
  - `ALU` parameter `MULDIV` so the pipeline and out-of-order cores build their ALU without the unused combinational MUL/DIV.
  - Figures in `docs/images/` with the out-of-order block diagram and its Graphviz source.
- v3
  - Out-of-order core with Tomasulo, a ROB, FLAGS renaming and BTFN prediction.
  - Iterative MUL/DIV unit that the pipeline stalls on.
  - Benchmark suite with a CPI comparison and the FLAGS renaming ablation.
  - The board runs all three cores.
- v2
  - 16-bit ISA with load/store, branches, HLT and memory mapped I/O.
  - 3-stage pipeline with forwarding and flushing.
  - Instruction level reference model and random program verification.
- v1
  - Fixed bugs in my original single-cycle lab design. The register file was wired in and clocking became edge triggered. Decode now uses the current opcode and the rotate, AF and CMP logic was fixed.
  - Self-checking testbenches and DE2 pin assignments.

## References

- R. M. Tomasulo, "An Efficient Algorithm for Exploiting Multiple Arithmetic Units," IBM J. Research and Development, 1967.
- J. E. Smith and A. R. Pleszkun, "Implementation of Precise Interrupts in Pipelined Processors," ISCA 1985.
- S. McFarling, "Combining Branch Predictors," DEC WRL Technical Note TN-36, 1993.
- K. C. Yeager, "The MIPS R10000 Superscalar Microprocessor," IEEE Micro, 1996.
- P. G. Sassone, J. Rupley II, E. Brekelbaum, G. H. Loh and B. Black, "Matrix Scheduler Reloaded," ISCA 2007.
- K. Aasaraai and A. Moshovos, "Towards a Viable Out-of-Order Soft Core," FPL 2009.
- A. Yasin, "A Top-Down Method for Performance Analysis and Counters Architecture," ISPASS 2014.
- C. Celio, P. Dabbelt, D. A. Patterson and K. Asanović, "The Renewed Case for the Reduced Instruction Set Computer," arXiv:1607.02318, 2016.
