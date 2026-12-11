`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: pause_menu
// Description: Pause menu drawn in the middle of the screen: a "MENU" title
//   and three big buttons (CONTINUE, START NEW GAME, EDIT MAP). Visual only,
//   the buttons do nothing yet.
//
//   Style: bevelled stone buttons (light top-left edge, dark bottom-right edge,
//   black outline) on the brown panel, to match the stone arena and the brown
//   info bar. Each button has a round icon on the left showing the board button
//   that picks it (up arrow = BTN UP, dot = BTN CENTER, down arrow = BTN DOWN),
//   drawn like the font: white, chunky 4 px pixels, 2 px drop shadow. The label
//   is centred in the space to its right.
//
//   Layout (screen pixels, centred on x = 720):
//     panel    : x 400 - 1039, y 250 - 679, 6 px dark border
//     title    : "MENU", 32 px tall, y 275, left-aligned with the buttons (x 360)
//     speed    : yellow right-arrow icon, "SPEED" + 3 bars on the same line,
//                right-aligned with the buttons (icon x 804 - 851, y 265 - 312,
//                text x 864 - 1023, bars x 1036 - 1079), bars lit = speed (1..3)
//     buttons  : x 440 - 999 (560 x 80), tops at y 345, 455, 565
//     icons    : 48 x 48 (12 x 12 font pixels), x 456 - 503, y = button top + 16
//     labels   : centred on x = 752 (the middle of the space right of the icon)
//
//   Timing: same as info_bar. Give it the NEXT pixel (nx, curr_y); rgb and on
//   are registered, so they come out one clock later, lined up with curr_x.
//   Uses bar_text from info_bar.v; menu_icon is at the bottom of this file.
//////////////////////////////////////////////////////////////////////////////////

module pause_menu (
    input             clk,
    input      [10:0] x,          // pixel to draw next clock (pass nx)
    input      [10:0] y,          // current line (pass curr_y)
    output reg [11:0] rgb,        // menu colour, 1 clock late
    output reg        on,         // 1 where the menu covers the screen, 1 clock late
    input      [1:0]  speed       // 1..3: how many speed bars are lit (0 = none)
);

    // ---------- Colours (12-bit RGB) ----------
    localparam [11:0] PANEL      = 12'hA50,   // brown panel (same as the info bar)
                      PANEL_EDGE = 12'h310,   // dark brown panel border
                      TITLE      = 12'hFE5,   // gold "MENU"
                      TITLE_SH   = 12'h310,   // title shadow
                      BTN_OUT    = 12'h111,   // button outline (near black)
                      BTN_HI     = 12'hBBB,   // bevel: lit top and left edges
                      BTN_FACE   = 12'h777,   // stone button face
                      BTN_LO     = 12'h444,   // bevel: shaded bottom and right edges
                      BTN_TEXT   = 12'hFFF,   // white label
                      TEXT_SH    = 12'h333,   // label and icon shadow
                      SPD_ON     = 12'hFE5,   // speed bar: lit (gold, like the title)
                      SPD_OFF    = 12'h620;   // speed bar: not lit (darker brown)

    // ---------- Layout ----------
    localparam PX0 = 320, PX1 = 1120, PY0 = 250, PY1 = 680, PB = 6;   // panel + border
    localparam BX0 = 360, BX1 = 1080, BH  = 80;                       // buttons
    localparam BY0 = 345, BY1 = 455,  BY2 = 565;                      // button tops
    localparam OL  = 2,   BV  = 4;                                    // outline, bevel width
    localparam IX  = 376;                                             // icon left edge

    // ---------- Panel ----------
    wire panel    = (x >= PX0)      && (x < PX1)      && (y >= PY0)      && (y < PY1);
    wire panel_in = (x >= PX0 + PB) && (x < PX1 - PB) && (y >= PY0 + PB) && (y < PY1 - PB);

    // ---------- Buttons ----------
    // The buttons never overlap, so work out which one this line is in and
    // draw that one: ry = position inside it (0..79), btop = its top.
    wire in_bx = (x >= BX0) && (x < BX1);
    wire row0  = (y >= BY0) && (y < BY0 + BH);
    wire row1  = (y >= BY1) && (y < BY1 + BH);
    wire row2  = (y >= BY2) && (y < BY2 + BH);
    wire btn   = in_bx && (row0 | row1 | row2);

    wire [10:0] btop = row0 ? BY0 : row1 ? BY1 : BY2;
    wire [10:0] rx   = x - BX0;          // 0 .. 559 inside the button
    wire [10:0] ry   = y - btop;         // 0 .. 79  inside the button

    wire b_out = btn && ((rx < OL) || (rx >= BX1 - BX0 - OL) || (ry < OL) || (ry >= BH - OL));
    wire b_lo  = btn && ((rx >= BX1 - BX0 - OL - BV) || (ry >= BH - OL - BV));   // bottom / right
    wire b_hi  = btn && ((rx < OL + BV) || (ry < OL + BV));                      // top / left

    // ---------- Icons: same style as the text (white, 4 px pixels, 2 px shadow) ----------
    wire g0_on, g1_on, g2_on, g0_sh, g1_sh, g2_sh;
    menu_icon #(.X0(IX),     .Y0(BY0 + 16), .KIND(0)) m_g0   (.x(x), .y(y), .on(g0_on));   // up arrow
    menu_icon #(.X0(IX),     .Y0(BY1 + 16), .KIND(1)) m_g1   (.x(x), .y(y), .on(g1_on));   // dot
    menu_icon #(.X0(IX),     .Y0(BY2 + 16), .KIND(2)) m_g2   (.x(x), .y(y), .on(g2_on));   // down arrow
    menu_icon #(.X0(IX + 2), .Y0(BY0 + 18), .KIND(0)) m_g0_s (.x(x), .y(y), .on(g0_sh));
    menu_icon #(.X0(IX + 2), .Y0(BY1 + 18), .KIND(1)) m_g1_s (.x(x), .y(y), .on(g1_sh));
    menu_icon #(.X0(IX + 2), .Y0(BY2 + 18), .KIND(2)) m_g2_s (.x(x), .y(y), .on(g2_sh));

    // ---------- Text (32 px tall), each with a 2 px shadow ----------
    // Labels are centred on x = 752: X0 = 752 - width / 2
    wire title_on, t0_on, t1_on, t2_on;
    wire title_sh, t0_sh, t1_sh, t2_sh;

    bar_text #(.X0(360), .Y0(275),      .SH(2), .LEN(4))  m_title  (.str("MENU"),           .x(x), .y(y), .on(title_on));
    bar_text #(.X0(624), .Y0(BY0 + 26), .SH(2), .LEN(8))  m_t0     (.str("CONTINUE"),       .x(x), .y(y), .on(t0_on));
    bar_text #(.X0(528), .Y0(BY1 + 26), .SH(2), .LEN(14)) m_t1     (.str("START NEW GAME"), .x(x), .y(y), .on(t1_on));
    bar_text #(.X0(464), .Y0(BY2 + 26), .SH(2), .LEN(18)) m_t2     (.str("EDIT MAP & RESTART"), .x(x), .y(y), .on(t2_on));

    bar_text #(.X0(362), .Y0(277),      .SH(2), .LEN(4))  m_title_s(.str("MENU"),           .x(x), .y(y), .on(title_sh));
    bar_text #(.X0(626), .Y0(BY0 + 28), .SH(2), .LEN(8))  m_t0_s   (.str("CONTINUE"),       .x(x), .y(y), .on(t0_sh));
    bar_text #(.X0(530), .Y0(BY1 + 28), .SH(2), .LEN(14)) m_t1_s   (.str("START NEW GAME"), .x(x), .y(y), .on(t1_sh));
    bar_text #(.X0(466), .Y0(BY2 + 28), .SH(2), .LEN(18)) m_t2_s   (.str("EDIT MAP & RESTART"), .x(x), .y(y), .on(t2_sh));

    // ---------- Speed: "SPEED" and 3 bars, right-aligned with the buttons ----------
    // The text is gold like the title, with the same 2 px shadow.
    wire spd_on, spd_sh;
    bar_text #(.X0(864), .Y0(275), .SH(2), .LEN(5)) m_spd   (.str("SPEED"), .x(x), .y(y), .on(spd_on));
    bar_text #(.X0(866), .Y0(277), .SH(2), .LEN(5)) m_spd_s (.str("SPEED"), .x(x), .y(y), .on(spd_sh));

    // Right-arrow icon left of "SPEED" (like the button icons, but yellow),
    // centred on the text line: 48 px tall, y 265 - 312
    wire gs_on, gs_sh;
    menu_icon #(.X0(804), .Y0(265), .KIND(3)) m_gs   (.x(x), .y(y), .on(gs_on));
    menu_icon #(.X0(806), .Y0(267), .KIND(3)) m_gs_s (.x(x), .y(y), .on(gs_sh));

    // Bars: 12 px wide, 4 px apart, 12 / 20 / 28 px tall, standing on the
    // letters' bottom line (y 302) so the tallest is as tall as the text.
    // Bar k is lit when speed > k. Each bar has the same 2 px shadow.
    localparam SBX = 1036, SBY = 303;                                 // left edge, line under the bars
    function sbar;                                                    // is (px, py) in bar k, moved by o?
        input [10:0] px, py;
        input [1:0]  k;
        input [1:0]  o;
        reg   [10:0] l, h;
        begin
            l    = SBX + 16 * k + o;                                  // left edge of bar k
            h    = 12 + 8 * k;                                        // its height
            sbar = (px >= l) && (px < l + 12) && (py < SBY + o) && (py >= SBY + o - h);
        end
    endfunction
    wire sb0 = sbar(x, y, 2'd0, 2'd0), sb1 = sbar(x, y, 2'd1, 2'd0), sb2 = sbar(x, y, 2'd2, 2'd0);
    wire sb_sh  = sbar(x, y, 2'd0, 2'd2) | sbar(x, y, 2'd1, 2'd2) | sbar(x, y, 2'd2, 2'd2);
    wire sb_bar = sb0 | sb1 | sb2;
    wire sb_lit = (sb0 && speed >= 2'd1) || (sb1 && speed >= 2'd2) || (sb2 && speed == 2'd3);

    // ---------- Pick the colour (first match wins), register it ----------
    always @(posedge clk) begin
        on <= panel;

        if      (title_on | spd_on | gs_on) rgb <= TITLE;      // gold title, SPEED, arrow
        else if (sb_lit)                   rgb <= SPD_ON;      // speed bars
        else if (sb_bar)                   rgb <= SPD_OFF;
        else if (title_sh | spd_sh | sb_sh | gs_sh) rgb <= TITLE_SH;
        else if (b_out)                    rgb <= BTN_OUT;
        else if (t0_on | t1_on | t2_on | g0_on | g1_on | g2_on) rgb <= BTN_TEXT;   // labels + icons
        else if (t0_sh | t1_sh | t2_sh | g0_sh | g1_sh | g2_sh) rgb <= TEXT_SH;    // their shadows
        else if (b_lo)                     rgb <= BTN_LO;
        else if (b_hi)                     rgb <= BTN_HI;
        else if (btn)                      rgb <= BTN_FACE;
        else if (panel_in)                 rgb <= PANEL;
        else                               rgb <= PANEL_EDGE;   // panel border
    end

endmodule


//////////////////////////////////////////////////////////////////////////////////
// menu_icon: one 48 x 48 icon drawn like the font: a 12 x 12 drawing, each
//   pixel 4 x 4 (the same size as the 32 px text's pixels).
//   KIND 0 = ring + up arrow, 1 = ring + dot, 2 = ring + down arrow,
//        3 = ring + right arrow.
//////////////////////////////////////////////////////////////////////////////////
module menu_icon #(
    parameter X0   = 0,
    parameter Y0   = 0,
    parameter KIND = 0
)(
    input  [10:0] x, 
    input  [10:0] y,
    output        on
);
    wire inside = (x >= X0) && (x < X0 + 48) && (y >= Y0) && (y < Y0 + 48);

    wire [10:0] rx  = x - X0;
    wire [10:0] ry  = y - Y0;
    wire [3:0]  col = rx[5:2];          // divide by 4: 0 .. 11
    wire [3:0]  row = ry[5:2];

    function [11:0] up_row;
        input [3:0] r;
        case (r)
            4'd0 : up_row = 12'b000011110000;
            4'd1 : up_row = 12'b001100001100;
            4'd2 : up_row = 12'b010000000010;
            4'd3 : up_row = 12'b010001100010;
            4'd4 : up_row = 12'b100011110001;
            4'd5 : up_row = 12'b100111111001;
            4'd6 : up_row = 12'b100001100001;
            4'd7 : up_row = 12'b100001100001;
            4'd8 : up_row = 12'b010001100010;
            4'd9 : up_row = 12'b010000000010;
            4'd10: up_row = 12'b001100001100;
            4'd11: up_row = 12'b000011110000;
            default: up_row = 12'd0;
        endcase
    endfunction

    function [11:0] dot_row;
        input [3:0] r;
        case (r)
            4'd0 : dot_row = 12'b000011110000;
            4'd1 : dot_row = 12'b001100001100;
            4'd2 : dot_row = 12'b010000000010;
            4'd3 : dot_row = 12'b010000000010;
            4'd4 : dot_row = 12'b100001100001;
            4'd5 : dot_row = 12'b100011110001;
            4'd6 : dot_row = 12'b100011110001;
            4'd7 : dot_row = 12'b100001100001;
            4'd8 : dot_row = 12'b010000000010;
            4'd9 : dot_row = 12'b010000000010;
            4'd10: dot_row = 12'b001100001100;
            4'd11: dot_row = 12'b000011110000;
            default: dot_row = 12'd0;
        endcase
    endfunction

    function [11:0] down_row;
        input [3:0] r;
        case (r)
            4'd0 : down_row = 12'b000011110000;
            4'd1 : down_row = 12'b001100001100;
            4'd2 : down_row = 12'b010000000010;
            4'd3 : down_row = 12'b010001100010;
            4'd4 : down_row = 12'b100001100001;
            4'd5 : down_row = 12'b100001100001;
            4'd6 : down_row = 12'b100111111001;
            4'd7 : down_row = 12'b100011110001;
            4'd8 : down_row = 12'b010001100010;
            4'd9 : down_row = 12'b010000000010;
            4'd10: down_row = 12'b001100001100;
            4'd11: down_row = 12'b000011110000;
            default: down_row = 12'd0;
        endcase
    endfunction

    function [11:0] right_row;
        input [3:0] r;
        case (r)
            4'd0 : right_row = 12'b000011110000;
            4'd1 : right_row = 12'b001100001100;
            4'd2 : right_row = 12'b010000000010;
            4'd3 : right_row = 12'b010000100010;
            4'd4 : right_row = 12'b100000110001;
            4'd5 : right_row = 12'b100111111001;
            4'd6 : right_row = 12'b100111111001;
            4'd7 : right_row = 12'b100000110001;
            4'd8 : right_row = 12'b010000100010;
            4'd9 : right_row = 12'b010000000010;
            4'd10: right_row = 12'b001100001100;
            4'd11: right_row = 12'b000011110000;
            default: right_row = 12'd0;
        endcase
    endfunction

    // KIND is a constant, so only one of the tables is built
    wire [11:0] line = (KIND == 0) ? up_row(row)   :
                       (KIND == 1) ? dot_row(row)  :
                       (KIND == 2) ? down_row(row) : right_row(row);

    assign on = inside && line[4'd11 - col];   // bit 11 = left pixel
endmodule
