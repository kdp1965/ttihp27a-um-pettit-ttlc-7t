/*
==============================================================================
ttlc_sfetch.v:  A streaming instruction fetch for the MC14500B from a QSPI
                flash.  Also supports bit-level read/write access to 4096 bits
                of external storage in the PMODs' PSRAM A or I/O device.

Copyright 2026 by Ken Pettit <pettitkd@gmail.com>
SPDX-License-Identifier: Apache-2.0

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

A program uses 16-bit words, one instruction each:

    {spare[3:0], address[7:0], opcode[3:0]}
   
A jmp takes two words, its own and the target PC in the next.
The PC is a word address (0, 1, 2) and the flash byte address is {BASE, pc, 1'b0}
since each word is 2 bytes.

Fetching from flash uses Fast Read Quad Output (0x6B):
  - CS low
  - 0x6B (the read command)
  - 24-bit address on SD0 one bit per SCK
  - Eight dummy clocks
  - Read a nibble per SCK on SD0-3 for as long as CS stays low

SCK runs only while a word is being assembled: when the core holds (a scan or
run low) the clock stops with CS low, which a flash allows indefinitely.  A jump,
a return or nopf (jump to address 0) raises CS and restarts the command at the new
address.  It has no prefetch: a word takes 8 clocks at SCK = clk/2, the core 2 more.
The signal `inst` stores the word during decode/execute.

The contract with the core:
 - ISSUE presents `inst` with ready high,
 - The core latches it at the falling edge when run is high
 - EXEC holds ready low for the clock the core executes in
 - The PC moves once - a jump, a return, nopf's zero, or one by one (two over a skipped
   jmp: the fetch sees the jmp opcode and consumes the target word itself).

The PSRAM:  4096 bits in the Pmod's first PSRAM, in two pages of 2048.
 - A word with address[7] set names a PSRAM bit: {word[15:12], address[6:0]}
 - Kept as a byte (0 or 1) at address {pg, bit} - pg is the I/O module's storage page bit
   (PG, 0x50), address bit 11 of the access.
 - The fetch does the access on the same SPI port SD0 / SD1 / SCK with the PSRAM's select
   (uio[6]) low and the flash's CS high.
 - The top module decides to drive the PSRAM's CS or the I/O modules's CS low based on XIO
 - When XIO is set, the transaction is decoded by an external device as expanded I/O
 - Uses the same single-line SPI module as the flash accesses.
 - Uses Fast Read 0x0B when an instruction read a bit (LD, LDC, AND, ANDC, OR, ORC, XNOR, IEN, OEN)
 - Uses Write 0x2 when an instruction writes a bit (STO, STOC)
 - The flash stream is restarted after the access.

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
   input  wire            write,         // the core's WRITE (a STO / STOC executing with OEN)
   input  wire            data_out,      // the bit it writes
   input  wire            pg,            // the storage page: address bit 11 of a PSRAM access (PG, 0x50)

   // the flash, and the PSRAM on the same SD0 / SD1 / SCK
   output reg             cs_n,
   output reg             psram_cs_n,
   output reg             sck,
   output wire            sd0_out,       // the command and address, SD0 as an output
   output wire            sd0_oe,
   input  wire [3:0]      sd_in,
   output reg             psram_bit      // the PSRAM bit read for the instruction held
);
   localparam [2:0] S_CMD = 3'd0, S_DUMMY = 3'd1, S_DATA = 3'd2, S_RESTART = 3'd3,
                    S_PDATA = 3'd4, S_HOLD = 3'd5;

   reg  [PCW-1:0] r_pc;
   reg  [15:0]    word;                  // the nibbles shift in; [11:0] becomes inst
   reg  [2:0]     state;
   reg  [5:0]     cnt;                   // 32 command bits (40 for a PSRAM write), 8 dummy clocks, 4 nibbles / 8 bits
   reg            have;                  // word holds the instruction at pc, not yet issued
   reg            ex;                    // EXEC
   reg            tgt;                   // the word being fetched is a jmp's target
   reg            take_tgt;              // the jmp was taken: restart at the target when it arrives
   reg            psram;                 // the command being sent is the PSRAM's, not the flash's
   reg            pwr;                   // ... a write (0x02, 40 bits), not a fast read (0x0B)
   reg            pread;                 // the word held waits for its PSRAM bit
   reg            wbit;                  // the bit a PSRAM write carries
   reg  [PCW-1:0] stack [0:DEPTH-1];

   // The command shifter's word, the first bit at [39]: the flash's Fast Read Quad Output
   // at the PC (32 bits), or the PSRAM's write (40: the byte is the bit) / fast read (32)
   // of the byte the instruction held in word names
   wire [10:0]    pbaddr   = {word[15:12], word[10:4]};
   wire [39:0]    cmd_addr = psram ? (pwr ? {8'h02, 12'd0, pg, pbaddr, 7'd0, wbit} : {8'h0b, 12'd0, pg, pbaddr, 8'd0})
                                   : {8'h6b, BASE, r_pc, 1'b0, 8'd0};    // 8 + 9 + 14 + 1 = 32 bits
   wire [63:0]    cmd_sh   = {cmd_addr, 24'd0};                          // indexed by ~cnt, in range for any cnt
   wire           cmd_end  = cnt == (psram && pwr ? 6'd39 : 6'd31);
   wire           op_is_jmp = inst[3:0] == 4'hc;

   // The word completing in S_DATA: its opcode is the nibble on sd_in, its address[7] is
   // word[7] before the shift.  A PSRAM bit an instruction reads (LD..XNOR, IEN, OEN)
   wire           nib_reads = (!sd_in[3] && |sd_in[2:0]) || sd_in[3:1] == 3'b101;
   wire           new_pread = word[7] && nib_reads;

   assign pc      = r_pc;
   assign inst    = word[11:0];           // the word stands still while have is high
   assign ready   = have && !tgt && !ex && !pread;
   assign exec    = ex;
   assign sd0_out = cmd_sh[~cnt];
   assign sd0_oe  = state == S_CMD;

   integer i;
   always @(posedge clk)
   begin
      if (!rst_n)
      begin
         r_pc       <= {PCW{1'b0}};
         state      <= S_RESTART;
         cnt        <= 6'd0;
         cs_n       <= 1'b1;
         psram_cs_n <= 1'b1;
         sck        <= 1'b0;
         have       <= 1'b0;
         ex         <= 1'b0;
         tgt        <= 1'b0;
         take_tgt   <= 1'b0;
         psram      <= 1'b0;
         pwr        <= 1'b0;
         pread      <= 1'b0;
      end
      else
      begin
         // The core side
         if (ex)
         begin
            ex <= 1'b0;
            // Test for program restart (jump to zero)
            if (flag_f)
            begin
               r_pc       <= {PCW{1'b0}};
               state      <= S_RESTART;
               have       <= 1'b0;
            end
            // Test for a RET from subroutine
            else if (rtn)
            begin
               r_pc       <= stack[0];
               state      <= S_RESTART;
               have       <= 1'b0;
            end
            else
            begin
               // Increment the PC
               r_pc <= r_pc + 1'b1;
               have <= 1'b0;

               // Check if this is a JMP opcode ... target PC is in the next word
               if (op_is_jmp)
               begin
                  tgt      <= 1'b1;               // the next word is the target
                  take_tgt <= jmp;                // taken, or skipped
               end

               // When accessing PSRAM or Ext I/O, we have to restart the fetch after
               if (inst[11] && write)             // a store to a PSRAM bit: the write, then the flash again
               begin
                  wbit  <= data_out;
                  psram <= 1'b1;
                  pwr   <= 1'b1;
                  state <= S_RESTART;
               end
            end
         end
         else if (ready && run)
            ex <= 1'b1;

         // The flash side
         case (state)
            S_RESTART:                            // both selects high for a clock, then the command
            begin
               cs_n       <= 1'b1;
               psram_cs_n <= 1'b1;
               sck        <= 1'b0;
               cnt        <= 6'd0;
               tgt        <= 1'b0;
               state      <= S_CMD;
            end
            S_CMD:                                // 32 bits on SD0, a bit per SCK (40 for a PSRAM write)
            begin
               if (psram)
                  psram_cs_n <= 1'b0;
               else
                  cs_n <= 1'b0;
               if (psram ? !psram_cs_n : !cs_n)   // CS low a clock before the first SCK (tSLCH):
               begin                              // the flash on the FPGA breakout missed the
                  sck <= !sck;                    // command when they moved together
                  if (sck)
                  begin
                     cnt <= cnt + 1'b1;
                     if (cmd_end)
                     begin
                        if (psram && pwr)         // the byte is written: the select up, the flash again
                        begin
                           psram <= 1'b0;
                           pwr   <= 1'b0;
                           state <= S_RESTART;
                        end
                        else
                           state <= S_DUMMY;
                     end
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
                     state <= psram ? S_PDATA : S_DATA;
                     cnt   <= 6'd0;
                  end
               end
            end
            S_PDATA:                              // the PSRAM's byte on SD1, a bit per SCK: the last is the bit
            begin
               sck <= !sck;
               if (sck)
               begin
                  cnt       <= cnt + 1'b1;
                  psram_bit <= sd_in[1];
                  if (cnt[2:0] == 3'd7)
                  begin
                     psram <= 1'b0;
                     pread <= 1'b0;                // ready: the core takes the word with its bit
                     state <= S_HOLD;
                  end
               end
            end
            S_HOLD:                               // the select up; the word executes, then the flash again
            begin
               sck        <= 1'b0;
               psram_cs_n <= 1'b1;
               if (ex)
                  state <= S_RESTART;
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
                           if (new_pread)        // its bit from the PSRAM before it is issued
                           begin
                              pread <= 1'b1;
                              psram <= 1'b1;
                              pwr   <= 1'b0;
                              state <= S_RESTART;
                           end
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

   // The data registers, no reset: the word is garbage until have, the stack until a jmp,
   // wbit and psram_bit until an access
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
