`timescale 1ns / 1ps
// map_scanner.v
// Reads the 180-key map-editor PCB (18 columns x 10 rows). Same scheme as the
// 3x3 keypad_test, scaled up: 3x 74HC595 drive one column low, 2x 74HC165
// read the rows. Drop-in for keypad_test in top.v: any/row/col feed
// mchange/mrow/mcol, and game_top's 60 Hz edge detect turns each press into
// one tile change.
//
// PCB wiring (schematic Rev A, follow the drawn wires, not the text notes):
//   595 chain: SER -> U1 -> U2 -> U3, so the first bit sent ends on U3.QH.
//     COL0-7   = U1 QH..QA   (slot 7..0)
//     COL8-15  = U2 QH..QA   (slot 15..8)
//     COL16    = U3 QC       (slot 18)
//     COL17    = U3 QB       (slot 17)
//   165 chain: MISO = U4 Q7, U4 DS = U5 Q7. Read order U4 D7..D0, U5 D7..D0:
//     ROW3 ROW2 ROW1 ROW0 ROW7 ROW6 ROW5 ROW4 ROW9 ROW8, then six 1s.
//   Rows have 10k pull-ups, so 0 = pressed. One diode per column, so three
//   keys held in an L shape show a ghost at the fourth corner; harmless here,
//   because any is already 1 and game_top only acts on its rising edge.

module map_scanner (
    input  wire         clk,          // 50 MHz
    output wire         sck, ser, rclk, load,
    input  wire         miso,
    output wire         any,          // 1 once one key has been held steadily for 15 ms
    output reg  [3:0]   row,          // lowest-numbered held key
    output reg  [4:0]   col,
    output wire [179:0] keys,         // keys[row*18 + col] = 1 while held
    output              present       // 1 = keypad answered on the last scan
);
    map_scan scan (.clk(clk), .sck(sck), .ser(ser), .rclk(rclk),
                   .load(load), .miso(miso), .keys(keys), .present(present));

    // lowest-numbered pressed key wins
    reg     any_raw;
    integer i;
    always @* begin
        any_raw = 1'b0; row = 4'd0; col = 5'd0;
        for (i = 179; i >= 0; i = i - 1)
            if (keys[i]) begin any_raw = 1'b1; row = i / 18; col = i % 18; end
    end

    // Only report a key once the same key, with the PCB present, has been seen on 15 one-ms
    // samples in a row: a real press lasts 100+ ms, the junk read while unplugging a few ms.
    reg [15:0] ms_cnt   = 16'd0;
    reg [3:0]  hold     = 4'd0;
    reg [8:0]  last_key = 9'd0;
    always @(posedge clk) begin
        ms_cnt <= (ms_cnt == 16'd49_999) ? 16'd0 : ms_cnt + 16'd1;   // 1 ms at 50 MHz
        if (ms_cnt == 16'd0) begin
            if (present && any_raw && {row, col} == last_key) begin
                if (hold != 4'd15) hold <= hold + 4'd1;
            end else
                hold <= 4'd0;
            last_key <= {row, col};
        end
    end
    assign any = (hold == 4'd15);

endmodule

// Scans the 18x10 matrix, one column every 93 steps (~1.7 ms for all 18)
module map_scan #(
    parameter integer TICK_DIV = 50   // clocks per step: 50 = 1 us at 50 MHz
)(
    input  wire         clk,
    output reg          sck  = 1'b0,  // JA1: 595 SRCLK + 165 CP (shared)
    output reg          ser  = 1'b1,  // JA2: U1 SER
    output reg          rclk = 1'b0,  // JA3: 595 RCLK (output latch)
    output reg          load = 1'b1,  // JA4: 165 /PL (low = snapshot rows)
    input  wire         miso,         // JA7: U4 Q7
    output reg  [179:0] keys = 180'd0, // keys[row*18 + col] = 1 while held
    output reg         present = 1'b0   // 1 = keypad answered on the last scan
);
    // one step per microsecond
    reg  [6:0] div = 7'd0;
    wire       tick = (div == TICK_DIV - 1);
    always @(posedge clk) div <= tick ? 7'd0 : div + 7'd1;

    reg  [6:0]  step = 7'd0;
    reg  [4:0]  col  = 5'd0;
    reg  [15:0] rows = 16'hFFFF;      // rows[15:8] = U4 D7..D0, rows[7:0] = U5 D7..D0

    // 595 output that drives this column (slot 0 = U1.QA ... slot 23 = U3.QH)
    reg  [4:0]  slot;
    always @* begin
        if      (col < 5'd8)   slot = 5'd7  - col;    // COL0-7  = U1 QH..QA
        else if (col < 5'd16)  slot = 5'd23 - col;    // COL8-15 = U2 QH..QA
        else if (col == 5'd16) slot = 5'd18;          // COL16   = U3 QC
        else                   slot = 5'd17;          // COL17   = U3 QB
    end
    wire [23:0] pattern = ~(24'd1 << slot);           // 0 on this column's slot only

    always @(posedge clk) if (tick) begin
        step <= step + 7'd1;
        if (step < 7'd48) begin                       // 0-47: shift 24 bits, slot 23 first
            if (!step[0]) begin sck <= 1'b0; ser <= pattern[23 - step[5:1]]; end
            else          sck <= 1'b1;
        end
        else if (step == 7'd48) begin sck <= 1'b0; rclk <= 1'b1; end  // 595 outputs change
        else if (step == 7'd49) rclk <= 1'b0;
        else if (step == 7'd59) load <= 1'b0;         // 10 us settle, then snapshot rows
        else if (step == 7'd60) load <= 1'b1;
        else if (step >= 7'd61 && step <= 7'd91) begin    // read 16 bits, U4 D7 first
            if (step[0]) begin sck <= 1'b0; rows <= {rows[14:0], miso}; end
            else           sck <= 1'b1;
        end
        else if (step == 7'd92) begin     
             if (rows[5:0] == 6'h3F) begin             // U5 D5..D0 are high on the PCB: only a real board returns them
                keys[col]       <= ~rows[12];         // ROW0 = U4 D4
                keys[col + 18]  <= ~rows[13];         // ROW1 = U4 D5
                keys[col + 36]  <= ~rows[14];         // ROW2 = U4 D6
                keys[col + 54]  <= ~rows[15];         // ROW3 = U4 D7
                keys[col + 72]  <= ~rows[8];          // ROW4 = U4 D0
                keys[col + 90]  <= ~rows[9];          // ROW5 = U4 D1
                keys[col + 108] <= ~rows[10];         // ROW6 = U4 D2
                keys[col + 126] <= ~rows[11];         // ROW7 = U4 D3
                keys[col + 144] <= ~rows[6];          // ROW8 = U5 D6
                keys[col + 162] <= ~rows[7];          // ROW9 = U5 D7
            end else
                keys <= 180'd0;                
                
            present <= (rows[5:0] == 6'h3F);
            col  <= (col == 5'd17) ? 5'd0 : col + 5'd1;
            step <= 7'd0;
        end
    end
endmodule
