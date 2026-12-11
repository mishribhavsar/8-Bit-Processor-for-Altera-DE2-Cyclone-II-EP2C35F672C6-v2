# Out-of-Order Core: How It Works

This explains `rtl/processor_ooo.v` (v4) from the ground up and walks through a real simulation trace. Everything here comes from the RTL and from `tb/tb_trace_ooo.v`, so you can rerun it and see the same thing. The v3 core is kept unchanged in `rtl/v3/` as the baseline.

## 1. Why out-of-order at all

The MUL/DIV unit takes 9 cycles. In the 3-stage pipeline, a `MUL` sits in EX for 9 cycles and everything behind it waits, even instructions that have nothing to do with the multiply (like `INC R1` for the loop counter).

An out-of-order core lets independent instructions go ahead while the multiply runs. It still updates registers and memory in program order, so software can't tell the difference.

v3 showed this works on multiply-bound loops. On branchy and memory-heavy code it lost to the in-order pipeline, both in cycles and, because its clock was much slower, in run time. v4 is about closing that gap.

## 2. The parts

| Structure | Size | Job |
|---|---|---|
| Fetch | 2 instructions / cycle | reads the ROM at `pc` and `pc + 1`, predicts JMP and BEQ/BNE, writes a 4-entry fetch queue |
| Branch predictor | 3 tables x 64 x 2-bit | bimodal, gshare and a chooser (McFarling tournament) |
| RAT | 5 entries: R0-R3 and FLAGS | "the latest value of this register comes from ROB entry *t*", or "the register file is up to date" |
| ROB | 8 entries (parameter), circular | every in-flight entry in program order and holds results until commit |
| RAT checkpoints | 1 per ROB entry | the RAT as it was right after a branch dispatched |
| RS_ALU | 4 + age matrix | ALU ops, CMP, BEQ/BNE, fused pairs |
| RS_MD | 2 + age matrix | MUL, DIV |
| RS_LS | 4 + age matrix | LD, LDR, ST, STR |
| Load/store unit | 2 stages | stage 1 picks a load or store and its address, stage 2 reads RAM |
| CDB | 1 result / cycle | broadcasts `(tag, value, flags)` to the ROB and all reservation stations |
| Architectural state | register file, flags, data RAM | changed only at commit |

Each reservation-station entry stores, for each source operand, either the value or the ROB tag it is waiting for. Unfused branches have a third operand: FLAGS.

Every v4 feature is a parameter, so each one can be switched off and measured:

| Parameter | Default | Meaning |
|---|---|---|
| `FLAG_RENAME` | 1 | 0: a branch waits until no flag-setter is in flight |
| `FUSE` | 1 | 0: no macro-op fusion |
| `BPRED` | 3 | 0 static BTFN, 1 bimodal, 2 gshare, 3 tournament |
| `EARLY` | 1 | 0: recover from a mispredict when the branch commits |
| `MEMDEP` | 1 | 0: a load waits until every older store has committed |
| `LSPIPE` | 1 | 0: one-stage load/store unit |
| `ROB` | 8 | ROB entries (power of 2) |
| `PB`, `GH` | 6, 6 | predictor table index bits, global history bits |

## 3. One instruction's life

1. Fetch (2 per cycle). The ROM has two read ports. Each cycle fetch reads `pc` and `pc + 1`, predecodes them and predicts:
   - `JMP` is always taken, so fetch goes straight to the target.
   - `BEQ`/`BNE` use the predictor. A predicted-taken branch redirects fetch in the same cycle, so there is no bubble.
   - If slot 0 redirects, slot 1 is dropped.
2. Decode, fuse, rename and dispatch (1 entry per cycle, in order).
   - If the head of the fetch queue is a flag-setting ALU op and the next instruction is `BEQ`/`BNE`, the two are fused into one entry (section 5).
   - The entry gets ROB entry `tail`. If it writes a register, `RAT[Rd] = tail`. If it sets flags, `RAT[FLAGS] = tail`.
   - Each source is read from the register file if it is not renamed. If it is renamed and ready it comes from the ROB. If its producer is on the CDB in this cycle it comes from the CDB. Otherwise the RS stores the tag and waits.
   - A branch saves a copy of the RAT (its checkpoint).
   - Entries with nothing to execute (LDI, NOP, JMP, HLT) are complete at once.
   - Dispatch stalls if the ROB or the needed reservation station is full.
3. Wake-up. Every cycle, each RS entry compares its waiting tags with the CDB tag and copies the value on a match.
4. Issue (out of order). Each reservation station picks its oldest ready entry using its age matrix (section 8).
5. Execute.
   - ALU: 1 cycle. A branch or fused pair also computes taken / not taken.
   - MUL/DIV: 9 cycles, one operation at a time.
   - Load/store: 2 stages. Loads check older stores first (section 7).
6. Write-back. Results wait in a small output register for the CDB. The oldest one wins.
7. Commit (in order, 1 entry per cycle). When the ROB head is ready it writes the register file, flags or memory. It frees its RAT entry if that entry still points at it. A branch also trains the predictor. A fused entry retires two instructions.

## 4. Flag renaming

Every ALU instruction in this ISA sets all five flags. Without renaming, FLAGS would be one register written by almost every instruction:
- each `BEQ`/`BNE` would have to wait until every older flag setter had finished
- consecutive ALU instructions would conflict on who writes FLAGS last (WAW).

With FLAGS in the RAT, every flag-setter produces a new FLAGS version tagged with its ROB entry. A branch depends only on the instruction whose flags it reads, normally the `CMP` just before it.

Measured with everything else in v4 turned on: switching flag renaming off makes the core need 63% more cycles (geomean). It then needs more cycles than the in-order pipeline on 6 of 8 benchmarks. It is still the most important single feature of this core.

## 5. Macro-op fusion

Almost every loop in this ISA ends in `CMP Rx, Ry` + `BNE` or `DEC Rx` + `BNE`. The branch only needs the flags of the instruction right before it. So v4 fuses a flag-setting ALU op (not MUL/DIV) with a directly following `BEQ`/`BNE`:
- One ROB entry and one RS_ALU entry hold both.
- The ALU computes the result and flags. The branch direction comes from that ZF in the same cycle.
- The fused branch needs no FLAGS operand, so it never waits on the flags rename.
- At commit the entry retires two instructions.

Dispatch and commit are one entry per cycle, so fusion is the only way this core gets past one instruction per cycle. `alu_loop` reaches IPC 1.21 and `pattern` 1.33. Turning fusion off costs 14% more cycles (geomean). Intel cores have fused CMP/TEST with Jcc since Core 2. Celio et al. (2016) argue for the same idea on RISC-V.

## 6. Branch prediction and recovery

Prediction at fetch. v3 predicted at dispatch with static BTFN, so every taken branch cost one bubble. v4 predicts in the fetch cycle, so a correctly predicted taken branch costs nothing.

The predictor. Static BTFN is wrong on forward branches that are usually taken. A bimodal table (one 2-bit counter per branch) learns each branch's bias. gshare (McFarling 1993) indexes its table with `pc XOR global history` so it can learn patterns. All of them were measured.

| Predictor | `sort` mispredicts | `count_gt` | `pattern` |
|---|---|---|---|
| static BTFN | 116 | 27 | 76 |
| bimodal | 77 | 25 | 27 |
| gshare | 88 | 35 | 4 |
| tournament (default) | 75 | 27 | 4 |

Neither bimodal nor gshare wins everywhere. `sort` and `count_gt` branch on data, where history only adds aliasing. `pattern` has a branch that repeats every 4 iterations, which only history can see. McFarling's tournament keeps both tables plus a chooser that learns, per branch, which one to trust. It is best or within two mispredicts of the best on every benchmark.

The history is updated speculatively at fetch. Each branch carries the history it used, so after a mispredict the history is repaired to that value plus the real outcome. The tables are trained at commit, with committed outcomes only.

Recovery at execute. v3 waited until a mispredicted branch reached the ROB head and then flushed everything. v4 recovers as soon as the branch executes, as the MIPS R10000 did:
- When a branch dispatches it saves a checkpoint of the RAT.
- The RS entry also stores the prediction and the pc to resume at if the prediction is wrong. The ALU compares the real direction with the prediction and registers the result, so recovery starts from a flip-flop.
- Recovery then:
  - restores the RAT from the checkpoint. A register stays renamed only if its producer is still in flight after this cycle's commit. The others read the register file
  - squashes every RS entry, unit output and MUL/DIV operation younger than the branch
  - sets `tail` to the entry after the branch and fixes `count`
  - clears the fetch queue, repairs the history and refetches.
- Older instructions keep executing and committing in the same cycle.

On these benchmarks the gain is small (1.3% geomean). The ROB has only 8 entries and the pipeline is short, so a mispredicted branch reaches the head soon anyway. It matters more on `count_gt` and `sort`, where mispredicts are frequent.

## 7. Memory ordering

Stores still write memory only at commit, so branch recovery stays precise. What changed is when a load may go.

- v3 (`MEMDEP = 0`): a load waits until no older store is left in the ROB.
- v4: a store's address is recorded in its ROB entry as soon as it is known. For `ST` that is at dispatch. For `STR` it is when its address register is ready, even if the data is not. A load then checks every older store, all ROB slots in parallel:
  - An older store has an unknown address. The load waits.
  - No older store goes to the same address. The load reads RAM.
  - Exactly one older store goes to the same address. The load takes its data once it is ready (store-to-load forwarding).
  - Two or more go to the same address. The load waits. This is rare and much cheaper in logic than finding the youngest one.
  - Address `0xFF` (input port) is never forwarded. Stores to it are ignored, so a load must read the switches.

This check is the deepest logic in the core (4 loads x 8 ROB slots x an 8-bit compare). So it runs one cycle ahead. Each cycle it checks every load in RS_LS and registers the answer. The pick then uses last cycle's answer. This is safe because the answer for a waiting load can only become more permissive. An unknown store address becomes known and store data becomes ready. No older store can appear later. The one thing that can change is that a store commits. Its data stays in its ROB entry for at least one more cycle and it is in RAM anyway. So the forwarded value is still right.

Disambiguation saves 5.5% of the cycles overall and 17% on `scale`, where every iteration stores to one array and loads from another.

## 8. Making it fast: Fmax

Cycles are only half of performance. A core is only faster if cycles / Fmax goes down. Every core was placed and routed on a Lattice ECP5 with the open source tools Yosys and nextpnr (`synth/`) because Quartus was not available in that environment. The critical path was found and fixed and the run was repeated. All numbers below are seed 1 and the README reports medians over 3 seeds.

| Step | Critical path after the step | Fmax |
|---|---|---|
| v4 features, first version | pick oldest load → address mux → 254-byte RAM read → forward mux | 31.0 MHz |
| 2-stage load/store unit (`LSPIPE`) | pick load → scan older stores in age order → address | 38.2 MHz |
| check older stores in parallel, by ROB slot | CDB arbitration → is this a mispredicted branch? → recovery | 44.4 MHz |
| prediction and resume pc kept in the RS, mispredict registered after the ALU | pick oldest ready ALU op (age compares) → ALU → flags | 46.2 MHz |
| age-matrix pick in all three reservation stations | commit-time flush logic (never used when `EARLY = 1`) | 51.5 MHz |
| remove commit flush when `EARLY = 1` | core loop, or the older-store scan → pick → address (depends on placement) | 57.2 MHz |
| store check registered, used one cycle later (section 7) | wake-up → pick → ALU → flags (the core loop) | 62.9 MHz |

Over 3 placement seeds the last step moved the median from 55.5 to 65.8 MHz. The 2-stage load/store unit and the registered store check are the only steps that cost cycles: 2.7% and up to 5% on the memory-heavy kernels. Every other step changed no cycle counts at all.

Age matrix (Sassone et al., ISCA 2007). Each RS entry keeps one bit for every other entry that says "that one is older than me". When an entry dispatches its row is set to the current busy entries. Its bit in every other row is cleared. The oldest ready entry is then the ready entry with no older ready entry. This is one AND-OR instead of subtracting and comparing ROB ages.

## 9. Trace: `mul_loop` with N = 4

Program:

```
03 loop: LDI R2, 7
04       MUL R2, R1    ; 9-cycle unit
05       ADD R0, R2    ; needs the MUL result
06       INC R1        ; independent
07       CMP R1, R3    ; fused with the BNE below
08       BNE loop
```

From `tb_trace_ooo` (t = ROB tag, CDB = broadcast value, `+br` = fused entry retiring its branch too):

```
cyc | dispatch (pc:instr ->tag) | issue            | CDB     | commit        | ROB
  5 | 04:6c80 ->t4             |                  | t0=04   |               | 4
  6 | 05:0100 ->t5             | MD:t4            |         | t0 pc 00      | 5
  7 | 06:5a00 ->t6             |                  |         | t1 pc 01      | 5
  8 | 07:3380 ->t7 fused       | ALU:t6           |         | t2 pc 02      | 5
  9 | 03:8407 ->t0             |                  | t6=02   | t3 pc 03      | 5
 10 | 04:6c80 ->t1             | ALU:t7           |         |               | 5
 11 | 05:0100 ->t2             |                  | t7=fe   |               | 6
 12 | 06:5a00 ->t3             |                  |         |               | 7
 13 | (stall)                  | ALU:t3           |         |               | 8
 14 | (stall)                  |                  | t3=03   |               | 8
 15 | (stall)                  |                  | t4=07   |               | 8
 16 | (stall)                  | ALU:t5 MD:t1     |         | t4 pc 04      | 8
 17 | 07:3380 ->t4 fused       |                  | t5=07   |               | 7
 ...
 27 | 07:3380 ->t1 fused       |                  | t2=15   |               | 7
 28 | (stall)                  | ALU:t1           |         | t2 pc 05      | 8
 29 | (stall)                  |                  | t1=00   | t3 pc 06      | 7  mispredict: recover, refetch at 09
 30 | -                        |                  |         | t4 pc 07 +br  | 6
 31 | 09:90fe ->t2             |                  |         | t5 pc 03      | 5
```

What to notice:
- Cycle 8: `CMP R1, R3` and `BNE loop` dispatch as one entry (t7).
- Cycle 9: the next iteration's `LDI` dispatches right after it. The `BNE` was predicted taken at fetch, so there is no bubble.
- Cycles 8–11: `INC` and the fused `CMP+BNE` run while the `MUL` (t4) is busy.
- Cycle 10: the second `MUL` (t1) dispatches while the first still owns the old `R2`. Renaming gives each its own entry.
- Cycle 16: the second `MUL` starts the cycle after the unit frees, so the multiplier never sits idle. The loop runs at the unit's limit, about 10 cycles per iteration.
- Cycle 29: the loop-exit branch (t1) was predicted taken but falls through. It recovers right away, while six older entries, including the third `MUL`, are still in flight and committing. With `EARLY = 0` it would wait to reach the ROB head first.
- Cycle 30: the fused entry t4 retires two instructions in one cycle.

## 10. Design choices and limitations

| Choice | Why | Cost |
|---|---|---|
| Single CDB, oldest first | simple and never starves the instruction the head waits for | at most 1 result per cycle |
| 1-wide dispatch and commit | fits a Cyclone II and fusion recovers some width | IPC ≤ 1 per entry, ≤ 2 with fusion |
| Unpipelined 9-cycle MUL/DIV | small | `mul_loop` and `muldiv_mix` stay MUL/DIV-bound (top-down: 40–50% of slots) |
| No speculative loads past unknown store addresses | never needs a replay | a load waits for every older `STR` address |
| Two matching older stores block a load | one-hot forwarding mux, no age priority | rare stalls |
| RAM with asynchronous read and reset-to-zero (ISA rule) | keeps the ISA simple | RAM built from flip-flops, not block RAM |

Natural next steps:
- a pipelined multiplier or a second MUL/DIV unit (the top-down chart shows this is now the limit on two benchmarks)
- speculative loads with a store set predictor (Chrysos and Emer 1998)
- 2-wide dispatch and commit
- splitting pick and execute to raise Fmax past the in-order pipeline.

## 11. Questions you should be able to answer

1. Why is a ROB needed if Tomasulo already handles dependencies? Registers and memory must change in program order, so a mispredicted branch can be undone and HLT stops at the exact instruction.
2. After recovery at execute, why check that a checkpointed tag is still in flight? Between the branch's dispatch and its execution, the producer may have committed. Its value is then in the register file and the tag may be reused. (Test: mutant "RAT restored without in-flight check".)
3. Why must the unit output registers be squashed on recovery? A younger load sitting in the load/store pipe would otherwise broadcast later with a tag that now belongs to a new instruction. (Caught by the invariant checker, not by end-state comparison.)
4. Why can't a fused pair include MUL? The branch direction comes from the ALU's ZF in the same cycle. MUL/DIV runs in another unit for 9 cycles.
5. Why does recovery start from the ALU output register and not the CDB? Checking the CDB meant arbitration → ROB lookup → recovery in one cycle, which was the critical path.
6. Why does gshare lose to bimodal on `sort`? Its swap branch depends on the data, not on history. Mixing history into the index spreads one branch over many counters. Each one then learns more slowly.
7. What limits `mul_loop`? The single unpipelined MUL/DIV unit: 9 cycles plus the CDB handshake, about 10 cycles per iteration.
8. Why is the out-of-order core slower than the pipeline on `hist` in run time? `hist` is a chain of read and write operations on the same few bytes. So there is little independent work to reorder. The core needs about as many cycles as the pipeline and its clock on the Lattice FPGA is about 6% slower.
9. Why is it safe to use last cycle's store check? While a load waits, its check can only change from "wait" to "go" (addresses and data only become known). The exception, a store committing, is harmless: its value is in RAM and still in its ROB entry.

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
