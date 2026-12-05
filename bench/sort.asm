; sort.asm -- bubble sort of N pseudo-random bytes (0..127) at ARR
;   data-dependent swap branch + store-to-load traffic between iterations
;   OUT = smallest element; ARR holds the sorted array at HLT
        .equ IN   0xFF
        .equ OUT  0xFE
        .equ ARR  0x40
        .equ NV   0xF0
        .equ LIM  0xF1
        LD   R3, [IN]       ; N
        ST   R3, [NV]
        LDI  R0, 0x5A       ; seed
        LDI  R1, ARR
gen:    LDI  R2, 0
        ADD  R2, R0
        LSL  R2
        LSL  R2
        ADD  R0, R2         ; 5x
        LDI  R2, 0x35
        ADD  R0, R2         ; x = 5x + 0x35
        LDI  R2, 0
        ADD  R2, R0
        LSR  R2             ; 0..127
        STR  R2, [R1]
        INC  R1
        DEC  R3
        BNE  gen
outer:  LD   R2, [NV]
        DEC  R2             ; pass length i
        BEQ  done
        ST   R2, [NV]
        LDI  R1, ARR
        ADD  R1, R2
        ST   R1, [LIM]      ; last j+1 address of this pass
        LDI  R3, ARR
inner:  LDR  R0, [R3]       ; a = a[j]
        INC  R3
        LDR  R1, [R3]       ; b = a[j+1]
        SUB  R1, R0         ; b - a < 0  <=>  a > b  (values < 128)
        LDI  R2, 0x80
        AND  R1, R2
        BEQ  next           ; already in order
        LDR  R1, [R3]       ; swap a[j] and a[j+1]
        STR  R0, [R3]
        DEC  R3
        STR  R1, [R3]
        INC  R3
next:   LD   R2, [LIM]
        CMP  R3, R2
        BNE  inner
        JMP  outer
done:   LD   R0, [ARR]
        ST   R0, [OUT]
        HLT
