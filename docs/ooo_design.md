# Out-of-Order Core Design Notes

These notes are for `rtl/processor_ooo.v`. The trace at the end comes from `tb/tb_trace_ooo.v` and can be run again.

## Why out-of-order

MUL and DIV take 9 cycles. In the pipeline everything behind a MUL has to wait even if it does not use the result. The out-of-order core lets the independent instructions run in that time and still updates registers and memory in program order.

## Main blocks

| Block | Size |
|---|---|
| Fetch | 2 instructions per cycle into a 4 entry queue |
| Branch predictor | 3 tables of 64 two bit counters |
| Rename table (RAT) | R0 to R3 and FLAGS |
| Reorder buffer (ROB) | 8 entries |
| ALU reservation station | 4 entries |
| MUL/DIV reservation station | 2 entries |
| Load/store reservation station | 4 entries |
| Common data bus (CDB) | 1 result per cycle |

These parameters switch the features on and off.

| Parameter | Default | Meaning |
|---|---|---|
| `FLAG_RENAME` | 1 | 0 makes a branch wait until no flag setter is in flight |
| `FUSE` | 1 | 0 turns fusion off |
| `BPRED` | 3 | 0 static BTFN, 1 bimodal, 2 gshare, 3 tournament |
| `EARLY` | 1 | 0 recovers when the branch commits |
| `MEMDEP` | 1 | 0 makes a load wait until every older store has committed |
| `LSPIPE` | 1 | 0 uses a one stage load/store unit |
| `ROB` | 8 | number of ROB entries |

## Path of an instruction

1. Fetch reads `pc` and `pc + 1` and predicts jumps and branches in the same cycle.
2. Dispatch gives the instruction a ROB entry and renames its destination register and FLAGS to that entry. A source comes from the register file or the ROB or the CDB. If it is not ready the reservation station stores the tag and waits.
3. Each reservation station issues its oldest ready entry.
4. The result goes on the CDB and wakes up the entries waiting for that tag. If two results are ready the older one goes first.
5. Commit happens in order. Registers, flags and memory change only at this point.

## FLAGS renaming

Every ALU instruction in this ISA writes all five flags. Without renaming a branch has to wait for every older ALU instruction. With FLAGS in the rename table each instruction makes its own copy of the flags and a branch waits only for the CMP it needs. Turning this off costs 63% more cycles.

## Fusion

Most loops end with CMP or DEC followed by BNE. The two are merged into one entry. The ALU finds the result and the branch direction in the same cycle. Dispatch and commit handle one entry per cycle so fusion is what allows an IPC above 1. Turning it off costs 14% more cycles.

## Branch prediction

| Predictor | `sort` mispredicts | `count_gt` mispredicts | `pattern` mispredicts |
|---|---|---|---|
| Static BTFN | 116 | 27 | 76 |
| Bimodal | 77 | 25 | 27 |
| Gshare | 88 | 35 | 4 |
| Tournament | 75 | 27 | 4 |

Bimodal is better when the branch depends on data. Gshare is better when the branch follows a pattern. The tournament predictor has a third table that picks between them for each branch.

Every branch saves a copy of the rename table at dispatch. If the prediction was wrong the core restores that copy as soon as the branch executes and removes the younger instructions. This saves only 1.3% of the cycles because the ROB has only 8 entries.

## Loads and stores

Stores write memory at commit. A store puts its address in the ROB as soon as it is known. A load then checks all the older stores.

| Older stores | What the load does |
|---|---|
| An address is still unknown | Waits |
| No match | Reads the RAM |
| One match | Takes the data from that store |
| Two or more matches | Waits |

Address FF is the input port and is never forwarded. Without this check the core needs 5.5% more cycles over all benchmarks and 25% more on `scale`.

## Clock speed

The first design of this core ran at 31.0 MHz on the Lattice ECP5. I fixed the slowest path one step at a time. The numbers are from placement seed 1.

| Change | Fmax |
|---|---|
| First design | 31.0 MHz |
| Load/store unit split into 2 stages | 38.2 MHz |
| Older stores checked in parallel | 44.4 MHz |
| Mispredict found in the ALU stage | 46.2 MHz |
| Age matrix to pick the oldest ready entry | 51.5 MHz |
| Unused flush logic at commit removed | 57.2 MHz |
| Store check registered one cycle early | 62.9 MHz |

The age matrix keeps one bit for each pair of entries that tells which one is older. It replaces subtracting ROB ages. The median over 3 seeds is 65.8 MHz.

## Trace of `mul_loop` with N = 4

```
03 loop: LDI R2, 7
04       MUL R2, R1
05       ADD R0, R2
06       INC R1
07       CMP R1, R3
08       BNE loop
```

In the trace `t` is the ROB tag and `+br` means the entry also retires its branch.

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

* INC and the fused CMP and BNE finish while the first MUL is still running.
* The second MUL is dispatched in cycle 10 while the first one still owns the old R2.
* The second MUL starts in cycle 16 which is right after the unit gets free.
* The last branch is predicted wrong and is corrected in cycle 29 while older instructions are still in flight.

## Limitations

* Only one result per cycle on the CDB
* One entry dispatched and committed per cycle
* MUL/DIV is not pipelined and limits `mul_loop` and `muldiv_mix`
* A load waits if any older store address is unknown
* The data RAM uses flip-flops because it is read asynchronously and cleared on reset
