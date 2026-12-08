`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 04.12.2026 05:05:50
// Design Name: 
// Module Name: keypad_test
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module keypad_test (
    input         clk,
    output        JD_SCK, JD_SER, JD_RCLK, JD_LOAD,
    input         JD_MISO,
    output reg any,
    output reg [1:0] row, col 
);
    wire [8:0] keys;
    matrix_scan scan (.clk(clk), .sck(JD_SCK), .ser(JD_SER), .rclk(JD_RCLK),
                      .load(JD_LOAD), .miso(JD_MISO), .keys(keys));

    // lowest-numbered pressed key wins
    
    integer   i;
    always @* begin
        any = 1'b0; row = 2'd0; col = 2'd0;
        for (i = 8; i >= 0; i = i - 1)
            if (keys[i]) begin any = 1'b1; row = i / 3; col = i % 3; end
    end

endmodule

// Scans the 3x3 matrix: 74HC595 drives one column low, 74HC165 reads the rows
module matrix_scan (
    input  wire       clk,           // 100 MHz
    output reg        sck  = 1'b0,   // JD1: 595 SRCLK + 165 CP (shared)
    output reg        ser  = 1'b1,   // JD2: 595 SER
    output reg        rclk = 1'b0,   // JD3: 595 RCLK (output latch)
    output reg        load = 1'b1,   // JD4: 165 /PL (low = snapshot rows)
    input  wire       miso,          // JD7: 165 Q7
    output reg  [8:0] keys = 9'd0    // keys[row*3 + col] = 1 while held
);
    // one step per microsecond: slow enough for breadboard jumper wires
    reg  [6:0] div = 7'd0;
    wire       tick = (div == 7'd49);
    always @(posedge clk) div <= tick ? 7'd0 : div + 7'd1;

    reg  [5:0] step = 6'd0;
    reg  [1:0] col  = 2'd0;
    reg  [7:0] rows = 8'hFF;                 // 165 inputs, rows[7] = D7 ... rows[0] = D0
    wire [7:0] pattern = ~(8'h80 >> col);    // MSB first: bit 7 -> QH = column 0

    always @(posedge clk) if (tick) begin
        step <= step + 6'd1;
        if (step < 6'd16) begin              // 0-15: shift the column pattern out
            if (!step[0]) begin sck <= 1'b0; ser <= pattern[7 - step[3:1]]; end
            else          sck <= 1'b1;
        end
        else if (step == 6'd16) begin sck <= 1'b0; rclk <= 1'b1; end  // 595 outputs change
        else if (step == 6'd17) rclk <= 1'b0;
        else if (step == 6'd27) load <= 1'b0;    // 10 us settle, then snapshot rows
        else if (step == 6'd28) load <= 1'b1;
        else if (step >= 6'd29 && step <= 6'd43) begin   // read D7 first, D0 last
            if (step[0]) begin sck <= 1'b0; rows <= {rows[6:0], miso}; end
            else           sck <= 1'b1;
        end
        else if (step == 6'd44) begin            // rows are active low
            keys[col]     <= ~rows[4];           // ROW0 = D4
            keys[col + 3] <= ~rows[5];           // ROW1 = D5
            keys[col + 6] <= ~rows[6];           // ROW2 = D6
            col  <= (col == 2'd2) ? 2'd0 : col + 2'd1;
            step <= 6'd0;
        end
    end
endmodule
