; The bench's program: the chain's inputs and the direct inputs to the outputs through
; every instruction class, a subroutine (the 1-deep stack), a skipped and a taken jump,
; and the PSRAM bits: written and read back (the first bank and the last bit), an AND
; operand, IEN's source, a store OEN disables and a store SKZ skips (neither writes).
;   out0 = in0 & in1      out1 = in2 | in3      out2 = in4 xnor in5    out7 = in6
;   out8 = in11 (IEN from M77)     out9 = in9 & in10 (AND M2000)
;   out10 = in8 (M10: the skipped STOC left it)   out11 = in7 (M9: the disabled STO left it)
;   out12 = !ui4 (M2047)   out13 = ui3 (M5)
;   out14 = D0 (read back)  out15 = in15 (through S0)   D0 = ui1   D1 = !ui2
        IEN  ONE
        OEN  ONE
        LD   IN0
        AND  IN1
        STO  OUT0
        LD   IN2
        OR   IN3
        STO  OUT1
        LD   P1
        STO  D0
        LD   P2
        STOC D1
        LD   IN15
        STO  S0
        LD   S0
        STO  OUT15
        LD   D0
        STO  OUT14
        LD   P3
        STO  M5            ; a PSRAM bit
        LD   P4
        STOC M2047         ; the last one
        LD   M5
        STO  OUT13
        LD   M2047
        STO  OUT12
        LD   IN9
        STO  M2000
        LD   IN10
        AND  M2000
        STO  OUT9
        LD   IN11
        STO  M77
        IEN  M77           ; in11 = 0: the loads read 0
        LD   ONE
        STO  OUT8
        IEN  ONE
        LD   IN7
        STO  M9
        OEN  ZERO
        LDC  IN7
        STO  M9            ; no write: OEN is off
        OEN  ONE
        LD   M9
        STO  OUT11
        LD   IN8
        STO  M10
        LD   ZERO
        SKZ
        STOC M10           ; skipped: RR is 0
        LD   M10
        STO  OUT10
        JMP  sub
        LD   IN6
        SKZ
        JMP  set7          ; skipped when in6 = 0
        LD   ZERO
        STO  OUT7
back:   NOPO               ; the scan
        NOPF               ; and over again
sub:    LD   IN4
        XNOR IN5
        STO  OUT2
        RTN
set7:   LD   ONE
        STO  OUT7
        JMP  back
