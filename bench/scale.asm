; scale.asm -- b[i] = 3 * a[i] + b[i-1]  (a = 1..N, prefix sum of the scaled array)
;   every iteration stores, and the next iteration's load is to a different
;   address, so a load only has to wait for older stores if it cannot tell
        .equ IN   0xFF
        .equ OUT  0xFE
        .equ A    0x40
        .equ B    0x80
        .equ LIM  0xF1
        LD   R3, [IN]       ; N
        LDI  R1, A
        LDI  R0, 1
init:   STR  R0, [R1]       ; a[i] = i + 1
        INC  R0
        INC  R1
        DEC  R3
        BNE  init
        ST   R1, [LIM]
        LDI  R3, A
        LDI  R1, 0          ; running value
loop:   LDR  R0, [R3]       ; a[i]
        LDI  R2, 3
        MUL  R0, R2
        ADD  R1, R0
        LDI  R2, 0x40
        ADD  R2, R3         ; &b[i]
        STR  R1, [R2]
        INC  R3
        LD   R2, [LIM]
        CMP  R3, R2
        BNE  loop
        ST   R1, [OUT]
        HLT
