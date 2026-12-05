; hist.asm -- 8-bin histogram of N pseudo-random bytes
;   read-modify-write of the same bins: true memory dependences through RAM
        .equ IN   0xFF
        .equ OUT  0xFE
        .equ ARR  0x40
        .equ HIST 0xE0
        .equ LIM  0xF1
        LD   R3, [IN]
        LDI  R0, 0x5A
        LDI  R1, ARR
gen:    LDI  R2, 0
        ADD  R2, R0
        LSL  R2
        LSL  R2
        ADD  R0, R2
        LDI  R2, 0x35
        ADD  R0, R2
        LDI  R2, 0
        ADD  R2, R0
        LSR  R2
        LSR  R2
        LSR  R2             ; spread the bins over higher bits
        STR  R2, [R1]
        INC  R1
        DEC  R3
        BNE  gen
        ST   R1, [LIM]
        LDI  R3, ARR
loop:   LDR  R0, [R3]
        LDI  R1, 7
        AND  R0, R1
        LDI  R1, HIST
        ADD  R0, R1         ; &hist[a & 7]
        LDR  R1, [R0]
        INC  R1
        STR  R1, [R0]
        INC  R3
        LD   R2, [LIM]
        CMP  R3, R2
        BNE  loop
        LD   R0, [HIST]
        ST   R0, [OUT]
        HLT
