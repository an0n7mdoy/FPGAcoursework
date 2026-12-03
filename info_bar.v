`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: info_bar
// Description: The 1440 x 100 information bar at the top of the screen.
//   Static for now: game name, group IDs, score (best of 5) and 3 lives each.
//
//   Layout (x ranges in screen pixels):
//     0 - 477    : "MARBLE CLASH" (32 px tall, gold, drop shadow)
//                  group IDs underneath (16 px tall, 3 IDs = 26 characters)
//     478 - 479  : thin divider
//     560 - 1360 : P1  hearts  score  hearts  P2   (centred on x = 960)
//                  "LIVES"  "BEST OF 5"  "LIVES" underneath
//     y 96 - 99  : amber line separating the bar from the arena
//
//   Timing: like the tile ROMs, give it the NEXT pixel (nx, curr_y). The colour
//   is registered, so it comes out one clock later, lined up with curr_x.
//////////////////////////////////////////////////////////////////////////////////

module info_bar (
    input             clk,
    input      [10:0] x,          // pixel to draw next clock (pass nx)
    input      [10:0] y,          // current line (pass curr_y)
    input      [1:0]  p1_lives,   // 0..3 hearts lit on the left
    input      [1:0]  p2_lives,   // 0..3 hearts lit on the right
    input      [2:0]  p1_score,   // shown as one digit
    input      [2:0]  p2_score,
    // dashes:
    input [7:0] p1_dash_cd,
    input [7:0] p2_dash_cd,
    output reg [11:0] rgb,         // colour, 1 clock late
    input player
);

    // ---------- Colours (12-bit RGB) ----------
    localparam [11:0] BG       = 12'h213,   // deep indigo background
                      ACCENT   = 12'hF90,   // amber bottom line
                      DIV      = 12'h436,   // divider
                      TITLE    = 12'hFC3,   // gold game name
                      SHADOW   = 12'h102,   // title drop shadow
                      ID_COL   = 12'hA9C,   // lavender IDs
                      SCORE    = 12'hFFF,   // white score
                      SUB      = 12'h87A,   // muted small labels
                      MY_COL   = 12'h4AF,   // blue: this board's player
                      OPP_COL  = 12'hF55,   // red:  the opponent
                      HEART    = 12'hE24,   // heart body
                      HEART_HI = 12'hFDD,   // heart shine
                      HEART_LOST = 12'h435, // lost life: dark heart
                      DASH_FULL  = 12'hFFF, // dash bar: charged part (white)
                      DASH_EMPTY = 12'h102; // dash bar: still recharging (dark)

    // ---------- Text ----------
    // SH = scale shift: each font pixel is 2^SH screen pixels.
    // SH = 2 -> 32 px tall characters, SH = 1 -> 16 px tall.
    // Score text "P1:P2": a digit's ASCII code is "0" + its value
    wire [7:0]  p1_digit  = 8'd48 + {5'd0, p1_score};
    wire [7:0]  p2_digit  = 8'd48 + {5'd0, p2_score};
    wire [23:0] score_str = {p1_digit, ":", p2_digit};

    wire title_on, shadow_on, ids_on, score_on, best_on, p1_on, p2_on, lives1_on, lives2_on;

    // One line of text each: top-left corner, size, number of characters, the text
    bar_text #(.X0(32),   .Y0(16), .SH(2), .LEN(12)) t_title  (.str("MARBLE CLASH"),               .x(x), .y(y), .on(title_on));
    bar_text #(.X0(36),   .Y0(20), .SH(2), .LEN(12)) t_shadow (.str("MARBLE CLASH"),               .x(x), .y(y), .on(shadow_on)); // 4 px down-right
    bar_text #(.X0(32),   .Y0(66), .SH(1), .LEN(26)) t_ids    (.str("U5682707 U5758580 U5621825"), .x(x), .y(y), .on(ids_on));
    bar_text #(.X0(912),  .Y0(18), .SH(2), .LEN(3))  t_score  (.str(score_str),                    .x(x), .y(y), .on(score_on));
    bar_text #(.X0(888),  .Y0(66), .SH(1), .LEN(9))  t_best   (.str("BEST OF 5"),                  .x(x), .y(y), .on(best_on));
    bar_text #(.X0(560),  .Y0(18), .SH(2), .LEN(2))  t_p1     (.str("P1"),                         .x(x), .y(y), .on(p1_on));
    bar_text #(.X0(1296), .Y0(18), .SH(2), .LEN(2))  t_p2     (.str("P2"),                         .x(x), .y(y), .on(p2_on));
    bar_text #(.X0(664),  .Y0(66), .SH(1), .LEN(5))  t_lives1 (.str("LIVES"),                      .x(x), .y(y), .on(lives1_on));
    bar_text #(.X0(1176), .Y0(66), .SH(1), .LEN(5))  t_lives2 (.str("LIVES"),                      .x(x), .y(y), .on(lives2_on));

    // ---------- Hearts (32 x 32 each) ----------
    wire [5:0] h_on, h_hi;
    bar_heart #(.X0(648))  h0 (.x(x), .y(y), .on(h_on[0]), .shine(h_hi[0]));   // P1
    bar_heart #(.X0(688))  h1 (.x(x), .y(y), .on(h_on[1]), .shine(h_hi[1]));
    bar_heart #(.X0(728))  h2 (.x(x), .y(y), .on(h_on[2]), .shine(h_hi[2]));
    bar_heart #(.X0(1160)) h3 (.x(x), .y(y), .on(h_on[3]), .shine(h_hi[3]));   // P2
    bar_heart #(.X0(1200)) h4 (.x(x), .y(y), .on(h_on[4]), .shine(h_hi[4]));
    bar_heart #(.X0(1240)) h5 (.x(x), .y(y), .on(h_on[5]), .shine(h_hi[5]));

    // Which hearts are still alive. Each side loses its inner heart first,
    // so the remaining hearts stay at the outer edge, mirrored left/right.
    wire [5:0] h_alive = { (p2_lives >= 2'd1),     // h5: P2 outer
                           (p2_lives >= 2'd2),     // h4
                           (p2_lives == 2'd3),     // h3: P2 inner
                           (p1_lives == 2'd3),     // h2: P1 inner
                           (p1_lives >= 2'd2),     // h1
                           (p1_lives >= 2'd1) };   // h0: P1 outer

    // DASH CD BARS:
    reg [5:0] p1_fill, p2_fill;
    always @(posedge clk) begin
        p1_fill <= 6'd60 - p1_dash_cd / 8'd3;
        p2_fill <= 6'd60 - p2_dash_cd / 8'd3;
    end

    // Box including the outline, and the 60 x 7 inside of it
    wire d1_box = (x >= 11'd559)  && (x <= 11'd620)  && (y >= 11'd68) && (y <= 11'd76);
    wire d2_box = (x >= 11'd1295) && (x <= 11'd1356) && (y >= 11'd68) && (y <= 11'd76);
    wire d1_in  = (x >= 11'd560)  && (x <= 11'd619)  && (y >= 11'd69) && (y <= 11'd75);
    wire d2_in  = (x >= 11'd1296) && (x <= 11'd1355) && (y >= 11'd69) && (y <= 11'd75);

    // Distance from the player's own end of the bar (0..59 inside it).
    // P1 fills from its left end, P2 from its right end: towards the centre.
    wire [10:0] d1_pos = x - 11'd560;
    wire [10:0] d2_pos = 11'd1355 - x;
    wire d1_white = d1_in && (d1_pos < {5'd0, p1_fill});
    wire d2_white = d2_in && (d2_pos < {5'd0, p2_fill});

    wire [11:0] p1_col = player ? OPP_COL : MY_COL;
    wire [11:0] p2_col = player ? MY_COL  : OPP_COL;


    // ---------- Lines ----------
    wire accent_on = (y >= 11'd96);
    wire div_on    = (x >= 11'd478) && (x < 11'd480) && (y >= 11'd16) && (y < 11'd84);

    // ---------- Pick the colour (first match wins), register it ----------
    always @(posedge clk) begin
        if      (accent_on)              rgb <= ACCENT;
        else if (div_on)                 rgb <= DIV;
        else if (title_on)               rgb <= TITLE;
        else if (shadow_on)              rgb <= SHADOW;
        else if (ids_on)                 rgb <= ID_COL;
        else if (score_on)               rgb <= SCORE;
        else if (best_on)                rgb <= SUB;
        else if (p1_on)                  rgb <= p1_col;
        else if (p2_on)                  rgb <= p2_col;
        else if (|(h_hi & h_alive))      rgb <= HEART_HI;
        else if (|(h_on & h_alive))      rgb <= HEART;
        else if (|h_on)                  rgb <= HEART_LOST;
        else if (d1_white | d2_white)    rgb <= DASH_FULL;
        else if (d1_in | d2_in)          rgb <= DASH_EMPTY;
        else if (d1_box)                 rgb <= p1_col;      // outline in the player's colour
        else if (d2_box)                 rgb <= p2_col;
        else if (lives1_on | lives2_on)  rgb <= SUB;
        else                             rgb <= BG;
    end

endmodule


//////////////////////////////////////////////////////////////////////////////////
// bar_text: one line of fixed text. on = 1 where a letter pixel is lit.
//   Font: 5x7 letters inside 8x8 cells, scaled up by 2^SH.
//////////////////////////////////////////////////////////////////////////////////
module bar_text #(
    parameter X0  = 0,                 // top-left corner on screen
    parameter Y0  = 0,
    parameter SH  = 1,                 // scale = 2^SH
    parameter LEN = 1                  // number of characters
)(
    input  [LEN*8-1:0] str,            // the text (a constant string)
    input  [10:0]      x,
    input  [10:0]      y,
    output             on
);
    localparam CELL = 8 << SH;         // character cell size in screen pixels

    wire inside = (x >= X0) && (x < X0 + LEN*CELL) &&
                  (y >= Y0) && (y < Y0 + CELL);

    wire [10:0] rx  = x - X0;          // position inside the text box
    wire [10:0] ry  = y - Y0;
    wire [10:0] idx = rx >> (SH + 3);  // which character
    wire [10:0] cx  = rx >> SH;        // font column (low 3 bits)
    wire [10:0] cy  = ry >> SH;        // font row    (low 3 bits)

    // Which character: the first character is in the top bits of str
    wire [7:0] ch = str[(LEN-1-idx)*8 +: 8];

    // Font: 7 rows x 5 pixels for the character, top row first
    reg [34:0] g;
    always @* begin
        case (ch)
            "0" : g = {5'b01110, 5'b10001, 5'b10011, 5'b10101, 5'b11001, 5'b10001, 5'b01110};
            "1" : g = {5'b00100, 5'b01100, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b11111};
            "2" : g = {5'b01110, 5'b10001, 5'b00001, 5'b00110, 5'b01000, 5'b10000, 5'b11111};
            "3" : g = {5'b01110, 5'b10001, 5'b00001, 5'b00110, 5'b00001, 5'b10001, 5'b01110};
            "4" : g = {5'b00011, 5'b00101, 5'b01001, 5'b10001, 5'b11111, 5'b00001, 5'b00001};
            "5" : g = {5'b11111, 5'b10000, 5'b11110, 5'b00001, 5'b00001, 5'b10001, 5'b01110};
            "6" : g = {5'b00110, 5'b01000, 5'b10000, 5'b11110, 5'b10001, 5'b10001, 5'b01110};
            "7" : g = {5'b11111, 5'b10001, 5'b00001, 5'b00010, 5'b00100, 5'b00100, 5'b00100};
            "8" : g = {5'b01110, 5'b10001, 5'b10001, 5'b01110, 5'b10001, 5'b10001, 5'b01110};
            "9" : g = {5'b01110, 5'b10001, 5'b10001, 5'b01111, 5'b00001, 5'b00010, 5'b01100};
            ":" : g = {5'b00000, 5'b01100, 5'b01100, 5'b00000, 5'b01100, 5'b01100, 5'b00000};
            "A" : g = {5'b01110, 5'b10001, 5'b11111, 5'b10001, 5'b10001, 5'b10001, 5'b10001};
            "B" : g = {5'b11110, 5'b10001, 5'b11110, 5'b10001, 5'b10001, 5'b10001, 5'b11110};
            "C" : g = {5'b01110, 5'b10001, 5'b10000, 5'b10000, 5'b10000, 5'b10001, 5'b01110};
            "D" : g = {5'b11110, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b11110};
            "E" : g = {5'b11111, 5'b10000, 5'b11100, 5'b10000, 5'b10000, 5'b10000, 5'b11111};
            "F" : g = {5'b11111, 5'b10000, 5'b11100, 5'b10000, 5'b10000, 5'b10000, 5'b10000};
            "G" : g = {5'b01111, 5'b10000, 5'b10011, 5'b10001, 5'b10001, 5'b10001, 5'b01110};
            "H" : g = {5'b10001, 5'b10001, 5'b11111, 5'b10001, 5'b10001, 5'b10001, 5'b10001};
            "I" : g = {5'b01110, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b01110};
            "J" : g = {5'b00001, 5'b00001, 5'b00001, 5'b00001, 5'b00001, 5'b10001, 5'b01110};
            "K" : g = {5'b10001, 5'b10010, 5'b11100, 5'b10010, 5'b10001, 5'b10001, 5'b10001};
            "L" : g = {5'b10000, 5'b10000, 5'b10000, 5'b10000, 5'b10000, 5'b10000, 5'b11111};
            "M" : g = {5'b10001, 5'b11011, 5'b10101, 5'b10001, 5'b10001, 5'b10001, 5'b10001};
            "N" : g = {5'b10001, 5'b11001, 5'b10101, 5'b10011, 5'b10001, 5'b10001, 5'b10001};
            "O" : g = {5'b01110, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b01110};
            "P" : g = {5'b11110, 5'b10001, 5'b11110, 5'b10000, 5'b10000, 5'b10000, 5'b10000};
            "Q" : g = {5'b01110, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10010, 5'b01101};
            "R" : g = {5'b11110, 5'b10001, 5'b11110, 5'b10001, 5'b10001, 5'b10001, 5'b10001};
            "S" : g = {5'b01111, 5'b10000, 5'b01110, 5'b00001, 5'b00001, 5'b10001, 5'b01110};
            "T" : g = {5'b11111, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00100};
            "U" : g = {5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b01110};
            "V" : g = {5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b01010, 5'b01010, 5'b00100};
            "W" : g = {5'b10001, 5'b10001, 5'b10001, 5'b10001, 5'b10101, 5'b11011, 5'b10001};
            "X" : g = {5'b10001, 5'b01010, 5'b00100, 5'b01010, 5'b10001, 5'b10001, 5'b10001};
            "Y" : g = {5'b10001, 5'b01010, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00100};
            "Z" : g = {5'b11111, 5'b00001, 5'b00010, 5'b00100, 5'b01000, 5'b10000, 5'b11111};
            default: g = 35'd0;        // space and anything not drawn
        endcase
    end

    // One row of the character, placed in columns 1-5 of the 8-wide cell.
    // Row 7 is always blank (gap between lines).
    reg [7:0] bits;
    always @* begin
        case (cy[2:0])
            3'd0: bits = {1'b0, g[34:30], 2'b00};
            3'd1: bits = {1'b0, g[29:25], 2'b00};
            3'd2: bits = {1'b0, g[24:20], 2'b00};
            3'd3: bits = {1'b0, g[19:15], 2'b00};
            3'd4: bits = {1'b0, g[14:10], 2'b00};
            3'd5: bits = {1'b0, g[9:5],   2'b00};
            3'd6: bits = {1'b0, g[4:0],   2'b00};
            default: bits = 8'd0;
        endcase
    end

    assign on = inside && bits[3'd7 - cx[2:0]];   // bit 7 is the left pixel
endmodule


//////////////////////////////////////////////////////////////////////////////////
// bar_heart: one 32 x 32 heart (8 x 8 drawing, each pixel 4 x 4) at (X0, Y0).
//////////////////////////////////////////////////////////////////////////////////
module bar_heart #(
    parameter X0 = 0,
    parameter Y0 = 18
)(
    input  [10:0] x,
    input  [10:0] y,
    output        on,       // heart body pixel
    output        shine     // small highlight pixel
);
    wire inside = (x >= X0) && (x < X0 + 32) && (y >= Y0) && (y < Y0 + 32);

    wire [10:0] rx  = x - X0;
    wire [10:0] ry  = y - Y0;
    wire [2:0]  col = rx[4:2];          // divide by 4
    wire [2:0]  row = ry[4:2];

    reg [7:0] line;
    always @* begin
        case (row)
            3'd0: line = 8'b01100110;
            3'd1: line = 8'b11111111;
            3'd2: line = 8'b11111111;
            3'd3: line = 8'b11111111;
            3'd4: line = 8'b01111110;
            3'd5: line = 8'b00111100;
            3'd6: line = 8'b00011000;
            default: line = 8'b00000000;
        endcase
    end

    assign on    = inside && line[3'd7 - col];
    assign shine = inside && (row == 3'd1) && (col == 3'd1);
endmodule
