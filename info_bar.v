`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: info_bar
// Description: The 1440 x 100 information bar at the top of the screen.
//
//   Layout (x ranges in screen pixels):
//     24  - 440  : "MARBLE CLASH" (32 px tall, gold, drop shadow)
//                  every 6 s a small marble rolls along under it (y 49 - 63)
//                  and each letter hops up as the marble passes
//                  group IDs underneath (16 px tall)
//     456 - 457  : divider
//     488 - 1016 : P1  hearts  score  hearts  P2   (centred on x = 752)
//                  dash bar  "FIRST TO 5"  dash bar underneath
//     1040 - 1041: divider
//     1096 - 1384: button controls, 32 x 32 icons with the button name under each
//                  pause (UP)   dash (LEFT)   settings (RIGHT)
//                  in map config instead: right arrow (RESET)   down arrow (EXIT)
//     y 96 - 99  : dark line separating the bar from the arena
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
    input player,
    input map_edit                 // 1 = map config: show its two controls on the right
);

    // ---------- Colours (12-bit RGB) ----------
    localparam [11:0] BG         = 12'hA50, // brown background (#AA5500)
                      ACCENT     = 12'h310, // dark line under the bar
                      DIV        = 12'h620, // dividers (darker brown)
                      TITLE      = 12'hFE5, // light gold game name
                      SHADOW     = 12'h310, // drop shadows (dark brown)
                      ID_COL     = 12'hFEC, // cream IDs
                      SCORE      = 12'hFFF, // white score
                      SUB        = 12'hFDB, // peach small labels
                      MY_COL     = 12'h9DF, // light blue: this board's player
                      OPP_COL    = 12'hFAA, // light red:  the opponent
                      HEART      = 12'hF22, // heart body
                      HEART_HI   = 12'hFDD, // heart shine
                      HEART_LOST = 12'h520, // lost life: dark heart
                      DASH_FULL  = 12'hFFF, // dash bar: charged part (white)
                      DASH_EMPTY = 12'h310, // dash bar: still recharging (dark)
                      ICON       = 12'hFFF, // icon main shape (white)
                      ICON_ACC   = 12'hFE5, // icon details (light yellow)
                      ICON_DIM   = 12'hFDB, // pause frame (peach)
                      KEY_COL    = 12'hFEC, // button names under the icons
                      MARBLE_A   = 12'h4AF, // title marble: light checker squares
                      MARBLE_B   = 12'h27C, // title marble: dark checker squares
                      MARBLE_HI  = 12'hFFF; // title marble: shine

    // ---------- Layout ----------
    // Centre block, symmetric about x = 752 (the middle of the score)
    localparam P1_X  = 488,   P2_X  = 952;               // "P1" / "P2" (64 px wide)
    localparam H1_X  = 568,   H2_X  = 824;               // first heart of each group (3 x 40 px)
    localparam SC_X  = 704;                              // score "P1:P2" (96 px wide)
    // Control icons: column centres 1112, 1240, 1368
    localparam I1_X  = 1096,  I2_X  = 1224,  I3_X = 1352;
    // Map config controls: column centres 1176, 1304 (centred in the same section)
    localparam E1_X  = 1160,  E2_X  = 1288;

    // ---------- Title animation: marble roll ----------
    // A frame starts when y drops back to 0 (vga holds curr_y at 0 in the
    // vertical blanking), the same trick drawcon uses for the lava.
    // anim counts frames 0 .. 359 (6 s). For anim 0 .. 94 (about 1.6 s) the
    // marble rolls from x = 0 to x = 470, 5 px per frame; the rest is a pause.
    reg [10:0] prev_y = 11'd0;
    reg [8:0]  anim   = 9'd0;
    always @(posedge clk) begin
        prev_y <= y;
        if (prev_y != 11'd0 && y == 11'd0)
            anim <= (anim == 9'd359) ? 9'd0 : anim + 9'd1;
    end

    // Registered (and the letter hops below): anim only changes once a frame, in the
    // blanking, so this costs nothing on screen and keeps the maths off the pixel path.
    reg         rolling = 1'b0;
    reg  [10:0] m_cx    = 11'd0;                                // marble centre x = anim * 5
    always @(posedge clk) begin
        rolling <= (anim < 9'd95);
        m_cx    <= ({2'd0, anim} << 2) + {2'd0, anim};
    end
    localparam  M_CY    = 56;                                   // marble centre y (radius 7)

    // The marble: a 15 px circle, blue checker that slides backwards as it
    // moves (looks like rolling), with a 2-pixel shine. Clipped at the divider.
    wire signed [11:0] m_dx = $signed({1'b0, x}) - $signed({1'b0, m_cx});
    wire signed [11:0] m_dy = $signed({1'b0, y}) - 12'sd56;
    wire [11:0] m_ax = m_dx[11] ? -m_dx : m_dx;                 // |dx|
    wire [11:0] m_ay = m_dy[11] ? -m_dy : m_dy;                 // |dy|
    wire        m_near = (m_ax <= 12'd7) && (m_ay <= 12'd7);
    wire [6:0]  m_d2   = m_ax[2:0] * m_ax[2:0] + m_ay[2:0] * m_ay[2:0];
    wire        m_on   = rolling && m_near && (m_d2 <= 7'd49) && (x < 11'd456);
    wire [11:0] m_u    = m_dx - $signed({1'b0, m_cx});         // pattern moves against the motion
    wire        m_chk  = m_u[2] ^ m_dy[2];                      // 4 px checker squares
    wire        m_hi   = m_on && (m_dy == -12'sd3) && (m_dx == -12'sd2 || m_dx == -12'sd1);

    // ---------- Title: 12 single letters, each with its own hop ----------
    // Letter i sits at x = 24 + 32 i (centre 40 + 32 i). The closer the marble
    // is, the higher it hops: within 8 px -> 6 px, 14 px -> 4 px, 20 px -> 2 px.
    // Feeding the letter y + hop draws it hop pixels higher. The shadow hops too.
    localparam [95:0] TITLE_STR = "MARBLE CLASH";
    wire [11:0] t_on, ts_on;
    genvar i;
    generate
        for (i = 0; i < 12; i = i + 1) begin : g_title
            wire [10:0] lc  = 11'd40 + 11'd32 * i;                    // centre x of letter i
            wire [10:0] d   = (m_cx > lc) ? (m_cx - lc) : (lc - m_cx);
            reg  [10:0] hop = 11'd0;
            always @(posedge clk)
                hop <= !rolling     ? 11'd0 :
                       (d < 11'd8)  ? 11'd6 :
                       (d < 11'd14) ? 11'd4 :
                       (d < 11'd20) ? 11'd2 : 11'd0;
            bar_text #(.X0(24 + 32 * i), .Y0(16), .SH(2), .LEN(1)) t_letter
                (.str(TITLE_STR[(11 - i) * 8 +: 8]), .x(x), .y(y + hop), .on(t_on[i]));
            bar_text #(.X0(28 + 32 * i), .Y0(20), .SH(2), .LEN(1)) t_letter_s   // 4 px down-right
                (.str(TITLE_STR[(11 - i) * 8 +: 8]), .x(x), .y(y + hop), .on(ts_on[i]));
        end
    endgenerate

    // ---------- Text ----------
    // SH = scale shift: each font pixel is 2^SH screen pixels.
    // SH = 2 -> 32 px tall characters, SH = 1 -> 16 px tall.
    // Score text "P1:P2": a digit's ASCII code is "0" + its value
    wire [7:0]  p1_digit  = 8'd48 + {5'd0, p1_score};
    wire [7:0]  p2_digit  = 8'd48 + {5'd0, p2_score};
    wire [23:0] score_str = {p1_digit, ":", p2_digit};

    wire title_on, shadow_on, ids_on, score_on, best_on, p1_on, p2_on;
    wire score_sh, p1_sh, p2_sh;
    wire k_left_on, k_centre_on, k_up_on;

    // One line of text each: top-left corner, size, number of characters, the text
    assign title_on  = |t_on;     // the title is now drawn letter by letter above
    assign shadow_on = |ts_on;
    bar_text #(.X0(24),   .Y0(66), .SH(1), .LEN(26)) t_ids    (.str("U5682707 U5758580 U5621825"), .x(x), .y(y), .on(ids_on));
    bar_text #(.X0(SC_X), .Y0(18), .SH(2), .LEN(3))  t_score  (.str(score_str),                    .x(x), .y(y), .on(score_on));
    bar_text #(.X0(672),  .Y0(66), .SH(1), .LEN(10)) t_best   (.str("FIRST TO 5"),                 .x(x), .y(y), .on(best_on));
    bar_text #(.X0(P1_X), .Y0(18), .SH(2), .LEN(2))  t_p1     (.str("P1"),                         .x(x), .y(y), .on(p1_on));
    bar_text #(.X0(P2_X), .Y0(18), .SH(2), .LEN(2))  t_p2     (.str("P2"),                         .x(x), .y(y), .on(p2_on));
    // Dark drop shadows (2 px down-right) so the score and P1 / P2 stand out on brown
    bar_text #(.X0(SC_X + 2), .Y0(20), .SH(2), .LEN(3)) t_score_s (.str(score_str), .x(x), .y(y), .on(score_sh));
    bar_text #(.X0(P1_X + 2), .Y0(20), .SH(2), .LEN(2)) t_p1_s    (.str("P1"),      .x(x), .y(y), .on(p1_sh));
    bar_text #(.X0(P2_X + 2), .Y0(20), .SH(2), .LEN(2)) t_p2_s    (.str("P2"),      .x(x), .y(y), .on(p2_sh));
    // Button names, centred under their icons
    bar_text #(.X0(1096), .Y0(66), .SH(1), .LEN(2))  t_k_left (.str("UP"),    .x(x), .y(y), .on(k_left_on));
    bar_text #(.X0(1208), .Y0(66), .SH(1), .LEN(4))  t_k_cent (.str("LEFT"),  .x(x), .y(y), .on(k_centre_on));
    bar_text #(.X0(1328), .Y0(66), .SH(1), .LEN(5))  t_k_up   (.str("RIGHT"), .x(x), .y(y), .on(k_up_on));
    // Map config: names under the two arrows
    wire k_reset_on, k_exit_on;
    bar_text #(.X0(1136), .Y0(66), .SH(1), .LEN(5))  t_k_rst  (.str("RESET"), .x(x), .y(y), .on(k_reset_on));
    bar_text #(.X0(1272), .Y0(66), .SH(1), .LEN(4))  t_k_exit (.str("EXIT"),  .x(x), .y(y), .on(k_exit_on));

    // ---------- Hearts (32 x 32 each) ----------
    wire [5:0] h_on, h_hi;
    bar_heart #(.X0(H1_X))      h0 (.x(x), .y(y), .on(h_on[0]), .shine(h_hi[0]));   // P1
    bar_heart #(.X0(H1_X + 40)) h1 (.x(x), .y(y), .on(h_on[1]), .shine(h_hi[1]));
    bar_heart #(.X0(H1_X + 80)) h2 (.x(x), .y(y), .on(h_on[2]), .shine(h_hi[2]));
    bar_heart #(.X0(H2_X))      h3 (.x(x), .y(y), .on(h_on[3]), .shine(h_hi[3]));   // P2
    bar_heart #(.X0(H2_X + 40)) h4 (.x(x), .y(y), .on(h_on[4]), .shine(h_hi[4]));
    bar_heart #(.X0(H2_X + 80)) h5 (.x(x), .y(y), .on(h_on[5]), .shine(h_hi[5]));

    // Heart shadows: the same hearts 2 px down-right, drawn dark underneath
    wire [5:0] hs_on, hs_unused;
    bar_heart #(.X0(H1_X + 2),  .Y0(20)) hs0 (.x(x), .y(y), .on(hs_on[0]), .shine(hs_unused[0]));
    bar_heart #(.X0(H1_X + 42), .Y0(20)) hs1 (.x(x), .y(y), .on(hs_on[1]), .shine(hs_unused[1]));
    bar_heart #(.X0(H1_X + 82), .Y0(20)) hs2 (.x(x), .y(y), .on(hs_on[2]), .shine(hs_unused[2]));
    bar_heart #(.X0(H2_X + 2),  .Y0(20)) hs3 (.x(x), .y(y), .on(hs_on[3]), .shine(hs_unused[3]));
    bar_heart #(.X0(H2_X + 42), .Y0(20)) hs4 (.x(x), .y(y), .on(hs_on[4]), .shine(hs_unused[4]));
    bar_heart #(.X0(H2_X + 82), .Y0(20)) hs5 (.x(x), .y(y), .on(hs_on[5]), .shine(hs_unused[5]));

    // Which hearts are still alive. Each side loses its inner heart first,
    // so the remaining hearts stay at the outer edge, mirrored left/right.
    wire [5:0] h_alive = { (p2_lives >= 2'd1),     // h5: P2 outer
                           (p2_lives >= 2'd2),     // h4
                           (p2_lives == 2'd3),     // h3: P2 inner
                           (p1_lives == 2'd3),     // h2: P1 inner
                           (p1_lives >= 2'd2),     // h1
                           (p1_lives >= 2'd1) };   // h0: P1 outer

    // ---------- Control icons (32 x 32 each) ----------
    wire pause_m, pause_a, dash_m, dash_a, cal_m, cal_a;
    bar_icon #(.X0(I1_X), .KIND(0)) i_pause (.x(x), .y(y), .main(pause_m), .acc(pause_a));
    bar_icon #(.X0(I2_X), .KIND(1)) i_dash  (.x(x), .y(y), .main(dash_m),  .acc(dash_a));
    bar_icon #(.X0(I3_X), .KIND(2)) i_cal   (.x(x), .y(y), .main(cal_m),   .acc(cal_a));
    // Map config: right arrow (RESET) and down arrow (EXIT), each in a ring
    wire rst_m, rst_a, exit_m, exit_a;
    bar_icon #(.X0(E1_X), .KIND(3)) i_rst   (.x(x), .y(y), .main(rst_m),   .acc(rst_a));
    bar_icon #(.X0(E2_X), .KIND(4)) i_exit  (.x(x), .y(y), .main(exit_m),  .acc(exit_a));

    // DASH CD BARS:
    reg [5:0] p1_fill, p2_fill;
    always @(posedge clk) begin
        p1_fill <= 6'd60 - p1_dash_cd / 8'd3;
        p2_fill <= 6'd60 - p2_dash_cd / 8'd3;
    end

    // Box including the outline, and the 60 x 7 inside of it (under "P1" / "P2")
    wire d1_box = (x >= P1_X - 1) && (x <= P1_X + 60) && (y >= 11'd68) && (y <= 11'd76);
    wire d2_box = (x >= P2_X - 1) && (x <= P2_X + 60) && (y >= 11'd68) && (y <= 11'd76);
    wire d1_in  = (x >= P1_X)     && (x <= P1_X + 59) && (y >= 11'd69) && (y <= 11'd75);
    wire d2_in  = (x >= P2_X)     && (x <= P2_X + 59) && (y >= 11'd69) && (y <= 11'd75);

    // Distance from the player's own end of the bar (0..59 inside it).
    // P1 fills from its left end, P2 from its right end: towards the centre.
    wire [10:0] d1_pos = x - P1_X;
    wire [10:0] d2_pos = (P2_X + 59) - x;
    wire d1_white = d1_in && (d1_pos < {5'd0, p1_fill});
    wire d2_white = d2_in && (d2_pos < {5'd0, p2_fill});

    wire [11:0] p1_col = player ? OPP_COL : MY_COL;
    wire [11:0] p2_col = player ? MY_COL  : OPP_COL;

    // ---------- Lines ----------
    wire accent_on = (y >= 11'd96);
    wire div_on    = ((x >= 11'd456)  && (x < 11'd458) ||
                      (x >= 11'd1040) && (x < 11'd1042)) && (y >= 11'd16) && (y < 11'd84);

    // ---------- Pick the colour (first match wins), register it ----------
    always @(posedge clk) begin
        if      (accent_on)              rgb <= ACCENT;
        else if (div_on)                 rgb <= DIV;
        else if (m_hi)                   rgb <= MARBLE_HI;   // title marble
        else if (m_on)                   rgb <= m_chk ? MARBLE_A : MARBLE_B;
        else if (title_on)               rgb <= TITLE;
        else if (shadow_on)              rgb <= SHADOW;
        else if (ids_on)                 rgb <= ID_COL;
        else if (score_on)               rgb <= SCORE;
        else if (best_on)                rgb <= SUB;
        else if (p1_on)                  rgb <= p1_col;
        else if (p2_on)                  rgb <= p2_col;
        else if (score_sh | p1_sh | p2_sh) rgb <= SHADOW;
        else if (|(h_hi & h_alive))      rgb <= HEART_HI;
        else if (|(h_on & h_alive))      rgb <= HEART;
        else if (|h_on)                  rgb <= HEART_LOST;
        else if (|hs_on)                 rgb <= SHADOW;      // heart shadows
        else if (d1_white | d2_white)    rgb <= DASH_FULL;
        else if (d1_in | d2_in)          rgb <= DASH_EMPTY;
        else if (d1_box)                 rgb <= p1_col;      // outline in the player's colour
        else if (d2_box)                 rgb <= p2_col;
        // control icons: map config shows RESET / EXIT, the game shows pause / dash / settings
        else if (map_edit) begin
            if      (rst_m | exit_m)         rgb <= ICON;       // arrows
            else if (rst_a | exit_a)         rgb <= ICON_DIM;   // rings
            else if (k_reset_on | k_exit_on) rgb <= KEY_COL;
            else                             rgb <= BG;
        end
        else if (pause_m)                rgb <= ICON;       // pause bars
        else if (pause_a)                rgb <= ICON_DIM;   // pause frame
        else if (dash_m)                 rgb <= MY_COL;      // the ball, in this board's colour
        else if (dash_a | cal_a)         rgb <= ICON_ACC;    // speed trail, gear centre
        else if (cal_m)                  rgb <= ICON;
        else if (k_left_on | k_centre_on | k_up_on) rgb <= KEY_COL;
        else                             rgb <= BG;
    end

endmodule


//////////////////////////////////////////////////////////////////////////////////
// bar_icon: one 32 x 32 control icon (16 x 16 drawing, each pixel 2 x 2).
//   KIND 0 = pause, 1 = dash (ball with speed trail), 2 = settings (gear),
//        3 = right arrow in a ring, 4 = down arrow in a ring (map config)
//   main / acc = the two colours of the drawing.
//////////////////////////////////////////////////////////////////////////////////
module bar_icon #(
    parameter X0   = 0,
    parameter Y0   = 18,
    parameter KIND = 0
)(
    input  [10:0] x,
    input  [10:0] y,
    output        main,
    output        acc
);
    wire inside = (x >= X0) && (x < X0 + 32) && (y >= Y0) && (y < Y0 + 32);

    wire [10:0] rx  = x - X0;
    wire [10:0] ry  = y - Y0;
    wire [3:0]  col = rx[4:1];          // divide by 2
    wire [3:0]  row = ry[4:1];

    function [31:0] pause_row;   // {main, accent} for one 16-pixel row
        input [3:0] r;
        case (r)
            4'd0 : pause_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd1 : pause_row = {16'b0000000000000000, 16'b0011111111111100};
            4'd2 : pause_row = {16'b0000000000000000, 16'b0100000000000010};
            4'd3 : pause_row = {16'b0000000000000000, 16'b0100000000000010};
            4'd4 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd5 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd6 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd7 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd8 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd9 : pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd10: pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd11: pause_row = {16'b0000011001100000, 16'b0100000000000010};
            4'd12: pause_row = {16'b0000000000000000, 16'b0100000000000010};
            4'd13: pause_row = {16'b0000000000000000, 16'b0100000000000010};
            4'd14: pause_row = {16'b0000000000000000, 16'b0011111111111100};
            4'd15: pause_row = {16'b0000000000000000, 16'b0000000000000000};
            default: pause_row = 32'd0;
        endcase
    endfunction

    function [31:0] dash_row;   // {main, accent} for one 16-pixel row
        input [3:0] r;
        case (r)
            4'd0 : dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd1 : dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd2 : dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd3 : dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd4 : dash_row = {16'b0000000000111100, 16'b0000000000000000};
            4'd5 : dash_row = {16'b0000000001111110, 16'b0011111100000000};
            4'd6 : dash_row = {16'b0000000011111111, 16'b0000000000000000};
            4'd7 : dash_row = {16'b0000000011111111, 16'b1111111100000000};
            4'd8 : dash_row = {16'b0000000011111111, 16'b1111111100000000};
            4'd9 : dash_row = {16'b0000000011111111, 16'b0000000000000000};
            4'd10: dash_row = {16'b0000000001111110, 16'b0001111100000000};
            4'd11: dash_row = {16'b0000000000111100, 16'b0000000000000000};
            4'd12: dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd13: dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd14: dash_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd15: dash_row = {16'b0000000000000000, 16'b0000000000000000};
            default: dash_row = 32'd0;
        endcase
    endfunction

    function [31:0] calib_row;   // {main, accent} for one 16-pixel row
        input [3:0] r;
        case (r)
            4'd0 : calib_row = {16'b0000000000000000, 16'b0000000000000000};
            4'd1 : calib_row = {16'b0000001111000000, 16'b0000000000000000};
            4'd2 : calib_row = {16'b0011001111001100, 16'b0000000000000000};
            4'd3 : calib_row = {16'b0011111111111100, 16'b0000000000000000};
            4'd4 : calib_row = {16'b0001111111111000, 16'b0000000000000000};
            4'd5 : calib_row = {16'b0001110000111000, 16'b0000000000000000};
            4'd6 : calib_row = {16'b0111100000011110, 16'b0000000000000000};
            4'd7 : calib_row = {16'b0111100000011110, 16'b0000000110000000};
            4'd8 : calib_row = {16'b0111100000011110, 16'b0000000110000000};
            4'd9 : calib_row = {16'b0111100000011110, 16'b0000000000000000};
            4'd10: calib_row = {16'b0001110000111000, 16'b0000000000000000};
            4'd11: calib_row = {16'b0001111111111000, 16'b0000000000000000};
            4'd12: calib_row = {16'b0011111111111100, 16'b0000000000000000};
            4'd13: calib_row = {16'b0011001111001100, 16'b0000000000000000};
            4'd14: calib_row = {16'b0000001111000000, 16'b0000000000000000};
            4'd15: calib_row = {16'b0000000000000000, 16'b0000000000000000};
            default: calib_row = 32'd0;
        endcase
    endfunction

    function [31:0] right_row;   // {main = arrow, accent = ring} for one 16-pixel row
        input [3:0] r;
        case (r)
            4'd0 : right_row = {16'b0000000000000000, 16'b0000011111100000};
            4'd1 : right_row = {16'b0000000000000000, 16'b0001100000011000};
            4'd2 : right_row = {16'b0000000000000000, 16'b0010000000000100};
            4'd3 : right_row = {16'b0000000010000000, 16'b0100000000000010};
            4'd4 : right_row = {16'b0000000011000000, 16'b0100000000000010};
            4'd5 : right_row = {16'b0000000011100000, 16'b1000000000000001};
            4'd6 : right_row = {16'b0000000011110000, 16'b1000000000000001};
            4'd7 : right_row = {16'b0001111111111000, 16'b1000000000000001};
            4'd8 : right_row = {16'b0001111111111000, 16'b1000000000000001};
            4'd9 : right_row = {16'b0000000011110000, 16'b1000000000000001};
            4'd10: right_row = {16'b0000000011100000, 16'b1000000000000001};
            4'd11: right_row = {16'b0000000011000000, 16'b0100000000000010};
            4'd12: right_row = {16'b0000000010000000, 16'b0100000000000010};
            4'd13: right_row = {16'b0000000000000000, 16'b0010000000000100};
            4'd14: right_row = {16'b0000000000000000, 16'b0001100000011000};
            4'd15: right_row = {16'b0000000000000000, 16'b0000011111100000};
            default: right_row = 32'd0;
        endcase
    endfunction

    function [31:0] down_row;   // {main = arrow, accent = ring} for one 16-pixel row
        input [3:0] r;
        case (r)
            4'd0 : down_row = {16'b0000000000000000, 16'b0000011111100000};
            4'd1 : down_row = {16'b0000000000000000, 16'b0001100000011000};
            4'd2 : down_row = {16'b0000000000000000, 16'b0010000000000100};
            4'd3 : down_row = {16'b0000000110000000, 16'b0100000000000010};
            4'd4 : down_row = {16'b0000000110000000, 16'b0100000000000010};
            4'd5 : down_row = {16'b0000000110000000, 16'b1000000000000001};
            4'd6 : down_row = {16'b0000000110000000, 16'b1000000000000001};
            4'd7 : down_row = {16'b0000000110000000, 16'b1000000000000001};
            4'd8 : down_row = {16'b0001111111111000, 16'b1000000000000001};
            4'd9 : down_row = {16'b0000111111110000, 16'b1000000000000001};
            4'd10: down_row = {16'b0000011111100000, 16'b1000000000000001};
            4'd11: down_row = {16'b0000001111000000, 16'b0100000000000010};
            4'd12: down_row = {16'b0000000110000000, 16'b0100000000000010};
            4'd13: down_row = {16'b0000000000000000, 16'b0010000000000100};
            4'd14: down_row = {16'b0000000000000000, 16'b0001100000011000};
            4'd15: down_row = {16'b0000000000000000, 16'b0000011111100000};
            default: down_row = 32'd0;
        endcase
    endfunction

    // KIND is a constant, so only one of the tables is built
    wire [31:0] line = (KIND == 0) ? pause_row(row) :
                       (KIND == 1) ? dash_row(row)  :
                       (KIND == 2) ? calib_row(row) :
                       (KIND == 3) ? right_row(row) : down_row(row);

    assign main = inside && line[16 + (4'd15 - col)];   // bit 15 of each half = left pixel
    assign acc  = inside && line[      (4'd15 - col)];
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
            "&" : g = {5'b01100, 5'b10010, 5'b10100, 5'b01000, 5'b10101, 5'b10010, 5'b01101};
            "!" : g = {5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00100, 5'b00000, 5'b00100};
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