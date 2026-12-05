; count_gt.asm -- count the elements >= 64 among N pseudo-random bytes (0..127)
;   the inner branch is taken about half the time with no pattern
        .equ IN   0xFF
        .equ OUT  0xFE
        .equ ARR  0x40
        .equ LIM  0xF1
        LD   R3, [IN]       ; N
        LDI  R0, 0x5A
        LDI  R1, ARR
gen:    LDI  R2, 0
        ADD  R2, R0
        LSL  R2
        LSL  R2
        ADD  R0, R2
        LDI  R2, 0x35
        ADD  R0, R2         ; x = 5x + 0x35
        LDI  R2, 0
        ADD  R2, R0
        LSR  R2
        STR  R2, [R1]
        INC  R1
        DEC  R3
        BNE  gen
        ST   R1, [LIM]      ; end address
        LDI  R3, ARR
        LDI  R0, 0          ; count
loop:   LDR  R1, [R3]
        LDI  R2, 0x40
        AND  R1, R2
        BEQ  skip
        INC  R0
skip:   INC  R3
        LD   R2, [LIM]
        CMP  R3, R2
        BNE  loop
        ST   R0, [OUT]
        HLT
