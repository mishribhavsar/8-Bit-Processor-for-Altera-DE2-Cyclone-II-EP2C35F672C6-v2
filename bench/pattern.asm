; pattern.asm -- microbenchmark: a branch whose outcome repeats every 4 iterations
;   (taken when i mod 4 = 0). A per-branch counter keeps guessing "not taken";
;   global history sees the pattern.
        .equ IN   0xFF
        .equ OUT  0xFE
        LD   R3, [IN]       ; N
        LDI  R0, 0          ; acc
        LDI  R1, 0          ; i
loop:   LDI  R2, 3
        AND  R2, R1         ; i mod 4
        BNE  skip
        ADD  R0, R1         ; every 4th iteration
skip:   INC  R0
        INC  R1
        CMP  R1, R3
        BNE  loop
        ST   R0, [OUT]
        HLT
