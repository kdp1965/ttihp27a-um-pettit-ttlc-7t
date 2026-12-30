; The bench's program for the DIRECT_FLOPS=0 variant (uo[7:3] = S0-S4): the chain's inputs and the direct inputs to the outputs through
; every instruction class, a subroutine (the 1-deep stack), a skipped and a taken jump.
;   out0 = in0 & in1      out1 = in2 | in3      out2 = in4 xnor in5    out7 = in6
;   out14 = S0 (read back)  out15 = in15 (through S5)   S0 = ui1   S1 = !ui2  (S0-S4 = uo[7:3])
;   out13 = S7 = ui3   out12 = S6 = !ui4   (storage bits where io_test.asm uses D7 and D5)
        IEN  ONE
        OEN  ONE
        LD   IN0
        AND  IN1
        STO  OUT0
        LD   IN2
        OR   IN3
        STO  OUT1
        LD   P1
        STO  S0
        LD   P2
        STOC S1
        LD   IN15
        STO  S5
        LD   S5
        STO  OUT15
        LD   S0
        STO  OUT14
        LD   P3
        STO  S7
        LD   P4
        STOC S6
        LD   S7
        STO  OUT13
        LD   S6
        STO  OUT12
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
