; The bench's program: the chain's inputs and the direct inputs to the outputs through
; every instruction class, a subroutine (the 1-deep stack), a skipped and a taken jump.
;   out0 = in0 & in1      out1 = in2 | in3      out2 = in4 xnor in5    out7 = in6
;   out14 = D0 (read back)  out15 = in15 (through S0)   D0 = ui1   D1 = !ui2
;   out13 = D7 = ui3   out12 = D5 = !ui4   (the three direct flops without a pin, two of them)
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
        STO  D7
        LD   P4
        STOC D5
        LD   D7
        STO  OUT13
        LD   D5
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
