/*
==============================================================================
ttlc_sfetch.v:  A streaming instruction fetch for the MC14500B from a QSPI
                flash - the sizing RTL for a TTLC on the 1x2 micro tile
                (2026-12-29); tested on the bench, at gate level and on the FPGA
                breakout (2026-12-30).

The program is 16-bit words, one instruction each: {spare[3:0], address[7:0],
opcode[3:0]}.  A jmp takes two words, its own and the target PC (a word
address) in the next.  The PC is the word address; the flash byte address is
{BASE, pc, 1'b0}.

Fast Read Quad Output (0x6B) as the player's streamer: CS low, the command
and the 24-bit address on SD0 one bit per SCK, eight dummy clocks, then a
nibble per SCK on SD0-3 for as long as CS stays low.  SCK runs only while a
word is being assembled: when the core holds (a scan, run low) the clock
stops with CS low, which a flash allows indefinitely.  A jump, a return or
nopf raises CS and restarts the command at the new address.  No prefetch:
a word takes 8 clocks at SCK = clk/2, the core 2 more.  inst is the
word register itself (it stands still while the core holds it).

The contract with the core is ttlc_fetch's: ISSUE presents inst with ready
high, the core latches it at the falling edge when run is high; EXEC holds
ready low for the clock the core executes in; at its end the PC moves once -
the jump's target, the return, nopf's zero, or on by one (two over a skipped
jmp: the fetch sees the jmp opcode and consumes the target word itself).
==============================================================================
*/
module ttlc_sfetch #(parameter PCW = 14, BASE = 9'h000, DEPTH = 1)
(
   input  wire            clk,
   input  wire            rst_n,
   input  wire            run,           // the core takes the instruction presented
   input  wire            jmp,           // the core's decoded JMP
   input  wire            rtn,           // ... RTN
   input  wire            flag_f,        // nopf executed: PC to 0
   output wire [11:0]     inst,          // {address[7:0], opcode[3:0]} = word[11:0]
   output wire            ready,
   output wire            exec,
   output wire [PCW-1:0]  pc,
   // the flash
   output reg             cs_n,
   output reg             sck,
   output wire            sd0_out,       // the command and address, SD0 as an output
   output wire            sd0_oe,
   input  wire [3:0]      sd_in
);
   localparam [1:0] S_CMD = 2'd0, S_DUMMY = 2'd1, S_DATA = 2'd2, S_RESTART = 2'd3;

   reg  [PCW-1:0] r_pc;
   reg  [15:0]    word;                  // the nibbles shift in; [11:0] becomes inst
   reg  [1:0]     state;
   reg  [5:0]     cnt;                   // 32 command bits, 8 dummy clocks, 4 nibbles
   reg            have;                  // word holds the instruction at pc, not yet issued
   reg            ex;                    // EXEC
   reg            tgt;                   // the word being fetched is a jmp's target
   reg            take_tgt;              // the jmp was taken: restart at the target when it arrives
   reg  [PCW-1:0] stack [0:DEPTH-1];

   wire [31:0]    cmd_addr = {8'h6b, BASE, r_pc, 1'b0};       // 8 + 9 + 14 + 1 = 32 bits
   wire           op_is_jmp = inst[3:0] == 4'hc;

   assign pc      = r_pc;
   assign inst    = word[11:0];           // the word stands still while have is high
   assign ready   = have && !tgt && !ex;
   assign exec    = ex;
   assign sd0_out = cmd_addr[31 - cnt[4:0]];
   assign sd0_oe  = state == S_CMD;

   integer i;
   always @(posedge clk)
   begin
      if (!rst_n)
      begin
         r_pc     <= {PCW{1'b0}};
         state    <= S_RESTART;
         cnt      <= 6'd0;
         cs_n     <= 1'b1;
         sck      <= 1'b0;
         have     <= 1'b0;
         ex       <= 1'b0;
         tgt      <= 1'b0;
         take_tgt <= 1'b0;
      end
      else
      begin
         // The core side
         if (ex)
         begin
            ex <= 1'b0;
            if (flag_f)
            begin
               r_pc       <= {PCW{1'b0}};
               state      <= S_RESTART;
               have       <= 1'b0;
            end
            else if (rtn)
            begin
               r_pc       <= stack[0];
               state      <= S_RESTART;
               have       <= 1'b0;
            end
            else
            begin
               r_pc <= r_pc + 1'b1;
               have <= 1'b0;
               if (op_is_jmp)
               begin
                  tgt      <= 1'b1;               // the next word is the target
                  take_tgt <= jmp;                // taken, or skipped
               end
            end
         end
         else if (ready && run)
            ex <= 1'b1;

         // The flash side
         case (state)
            S_RESTART:                            // CS high for a clock, then the command
            begin
               cs_n  <= 1'b1;
               sck   <= 1'b0;
               cnt   <= 6'd0;
               tgt   <= 1'b0;
               state <= S_CMD;
            end
            S_CMD:                                // 32 bits on SD0, a bit per SCK
            begin
               cs_n <= 1'b0;
               if (!cs_n)                         // CS low a clock before the first SCK (tSLCH):
               begin                              // the flash on the FPGA breakout missed the
                  sck <= !sck;                    // command when they moved together
                  if (sck)
                  begin
                     cnt <= cnt + 1'b1;
                     if (cnt == 6'd31)
                        state <= S_DUMMY;
                  end
               end
            end
            S_DUMMY:                              // eight clocks
            begin
               sck <= !sck;
               if (sck)
               begin
                  cnt <= cnt + 1'b1;
                  if (cnt[2:0] == 3'd7)
                  begin
                     state <= S_DATA;
                     cnt   <= 6'd0;
                  end
               end
            end
            S_DATA:                               // a nibble per SCK while a word is wanted
            begin
               if (!have)
               begin
                  sck <= !sck;
                  if (sck)
                  begin
                     cnt  <= cnt + 1'b1;
                     if (cnt[1:0] == 2'd3)
                     begin
                        if (tgt)
                        begin
                           tgt <= 1'b0;       // the target word: restart there, or skip it
                           if (take_tgt)
                           begin
                              r_pc       <= {word[PCW-5:0], sd_in};   // the target's low PCW bits
                              state      <= S_RESTART;
                           end
                           else
                              r_pc <= r_pc + 1'b1;
                        end
                        else
                        begin
                           have <= 1'b1;
                        end
                     end
                  end
               end
               else
                  sck <= 1'b0;
            end
         endcase
      end
   end

   // The data registers, no reset: the word is garbage until have, the stack until a jmp
   always @(posedge clk)
   begin
      if (state == S_DATA && !have && sck)
         word <= {word[11:0], sd_in};
      if (ex && !flag_f && !rtn && op_is_jmp && jmp)
      begin
         for (i = DEPTH - 1; i > 0; i = i - 1)
            stack[i] <= stack[i - 1];
         stack[0] <= r_pc + 2'd2;
      end
      else if (ex && !flag_f && rtn)
         for (i = 0; i < DEPTH - 1; i = i + 1)
            stack[i] <= stack[i + 1];
   end
endmodule
