# 8-Bit Out-of-Order RISC Processor

An 8-bit RISC processor in Verilog HDL with a 16-bit instruction encoding. It has 25 instructions and 5 flags. The same instruction set is built in three ways. There is a single cycle core, a 3 stage pipeline and an out-of-order core based on Tomasulo. All three run side by side in the board wrapper for the Altera DE2.

The first version of this project is [here](https://github.com/mishribhavsar/8-Bit-Processor-for-Altera-DE2-Cyclone-II-EP2C35F672C6). Its out-of-order core is called v1 in the results below.

| Core | File |
|---|---|
| Single cycle | `rtl/processor.v` |
| 3 stage pipeline | `rtl/processor_pipe.v` |
| Out-of-order v2 | `rtl/processor_ooo.v` |
| Out-of-order v1 | `rtl/v1/processor_ooo_v1.v` |

## Out-of-order core

- 8 entry reorder buffer with 3 reservation stations and one common data bus
- Registers and FLAGS are both renamed to remove WAR and WAW hazards
- Tournament branch predictor made of a bimodal table and a gshare table
- A flag setting ALU instruction such as CMP is fused with the BEQ or BNE right after it
- A wrong branch is corrected at execute using a saved copy of the rename table
- Loads check the address of older stores and take the data directly when it matches

Simulation of `mul_loop` in GTKWave. `md_busy` stays high for 9 cycles during the MUL and the ALU keeps issuing other instructions in that time. `commit_tag` shows that they still commit in order.

![mul_loop waveform](docs/images/mul_loop_waveform.png)

The design is explained in [docs/ooo_design.md](docs/ooo_design.md).

## Results

The out-of-order core takes 1.39x fewer cycles than the pipeline over 8 benchmarks. This is the geometric mean. The highest IPC is 1.33 on `pattern`.

| Benchmark | Instructions | Pipeline cycles | v1 cycles | v2 cycles | v2 IPC | Speedup over pipeline |
|---|---|---|---|---|---|---|
| `sort` | 2835 | 3428 | 4384 | 3367 | 0.84 | 1.02x |
| `count_gt` | 1362 | 1650 | 1680 | 1406 | 0.97 | 1.17x |
| `hist` | 1687 | 1925 | 2068 | 1941 | 0.87 | 0.99x |
| `scale` | 647 | 1165 | 1023 | 821 | 0.79 | 1.42x |
| `pattern` | 729 | 1079 | 1213 | 548 | 1.33 | 1.97x |
| `alu_loop` | 507 | 707 | 616 | 418 | 1.21 | 1.69x |
| `mul_loop` | 598 | 1687 | 1007 | 1002 | 0.60 | 1.68x |
| `muldiv_mix` | 895 | 2875 | 1997 | 1992 | 0.45 | 1.44x |

Simulation of `pattern` in GTKWave with both cores running the same program. The pipeline finishes in 1079 cycles and the out-of-order core finishes in 548.

![pattern waveform](docs/images/pattern_waveform.png)

`hist` is slightly slower than the pipeline because it keeps reading and writing the same few bytes and leaves very little to reorder. `mul_loop` and `muldiv_mix` are limited by the 9 cycle MUL/DIV unit.

I also turned off one feature at a time to see how much each one helps. FLAGS renaming matters the most. Without it the core needs 63% more cycles.

### Area and clock speed

| Core | LUT4 | FF | Fmax |
|---|---|---|---|
| Single cycle | 276 | 45 | 29.9 MHz |
| 3 stage pipeline | 565 | 198 | 69.9 MHz |
| Out-of-order v1 | 1948 | 711 | 38.3 MHz |
| Out-of-order v2 | 5076 | 1426 | 65.8 MHz |

These numbers are from Yosys and nextpnr for a Lattice ECP5 and are only meant to compare the cores with each other. The Cyclone II numbers will be different. Fmax is the median of 3 runs. At these clock speeds v2 is 1.30x faster than the pipeline in run time.

### Layout of the pipeline on Sky130

The 3 stage pipeline was also taken from Verilog to GDSII with the open source Sky130 PDK. The flow uses Yosys and OpenROAD with KLayout for the DRC and Magic with Netgen for the LVS.

![Layout of the pipeline in KLayout](docs/images/pipeline_layout.png)

| | |
|---|---|
| Clock | 15 ns (66.7 MHz) |
| Setup slack at 100 °C and 1.60 V | 0.35 ns |
| Hold slack at −40 °C and 1.95 V | 0.15 ns |
| Cells after synthesis | 7814 |
| Flip flops | 2257 |
| Die | 454.5 µm × 454.5 µm |
| DRC and antenna violations | 0 |
| LVS | match |

Most of the flip flops are the 254 byte data memory. The final gates were simulated on 12 inputs and gave the correct sum each time.

This is only the core without pads or metal fill and it has not been fabricated. The program is fixed in the ROM during synthesis. One net is above the slew limit by 0.02 ns at the slow corner.

The scripts and reports are in [asic](asic).

## Instruction set

```
R-type   [15:11] opcode | [10:9] Rd | [8:7] Rs | [6:0] 0
I-type   [15:11] opcode | [10:9] Rd | [8]   0  | [7:0] imm8
```

| Opcode | Instruction | Operation | Flags |
|---|---|---|---|
| 00 | `ADD Rd, Rs` | Rd ← Rd + Rs | Z P C O A |
| 01 | `SUB Rd, Rs` | Rd ← Rd − Rs | Z P C(borrow) O A |
| 02 to 04 | `AND` / `OR` / `XOR Rd, Rs` | bitwise | Z P, C=O=A=0 |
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

Addresses 00 to FD are RAM. FE is the output port and FF is the input port.

## Verification

Every core is checked against an instruction level reference model each time an instruction retires.

- 1,300 random programs on each core
- All input combinations of the ALU and the MUL/DIV unit
- Checks on the internal state of the out-of-order core in every clock cycle
- 16 faults injected into the out-of-order core one at a time and the testbench caught all 16

Run everything with Icarus Verilog using `./sim/run_iverilog.sh`. For ModelSim use `do run_modelsim.do` from the `sim` folder. The fault injection is in `sim/run_mutations.py`.

## Running on the DE2 board

1. Open `quartus/processor.qpf` in Quartus II 13.0 SP1 and compile it.
2. Program the board in JTAG mode with `output_files/processor.sof`.
3. Set SW[7:0] to 10 and press KEY[0] to reset. Then set SW[17] to 1.
4. All three cores should stop with LEDR showing 0x37 which is 55.

KEY[1] steps the clock once when SW[17] is 0.

The v2 core has been tested only in simulation so far and not on the physical board.
