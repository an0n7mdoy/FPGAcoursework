`timescale 1ns / 1ps

// Game end: VICTORY (blue rays, gold trophy) on the winning board,
// DEFEAT (red rays, the trophy cracks and shatters) on the losing one.
// on = the end screen covers the arena; rgb is lined up with curr_x.
module end_screen (
    input         pixclk,
    input  [10:0] curr_x,
    input  [10:0] curr_y,
    input         player,
    input         game_over,                // game_top clock domain, synced here
    input  [8:0]  vic_cd,                   // game_top clock domain, synced here
    input         map_edit,
    input  [2:0]  my_score_p,               // already synced to pixclk
    input  [2:0]  two_score_p,
    input  [11:0] scene_rgb,                // the game picture, faded out at the start
    output        on,
    output [11:0] rgb
);

wire [10:0] nx = curr_x + 11'd1;            // next pixel, like in drawcon

// ================= Game end: VICTORY / DEFEAT screen (5 s) =================
// The winning board shows VICTORY (blue rays, gold trophy grows in).
// The losing board shows DEFEAT (red rays, the trophy cracks and shatters).
// Both words sit above the pause menu panel (y 250 - 679) and the score line
// below it, so they stay visible when the menu opens after the 5 s.
//
// game_over / vic_cd come from game_top's clock: sync them like the scores.
reg       go_s1 = 1'b0, go_s2 = 1'b0;
reg [8:0] vcd_s1 = 9'd0, vcd_s2 = 9'd0;
always @(posedge pixclk) begin
    go_s1  <= game_over;  go_s2  <= go_s1;
    vcd_s1 <= vic_cd;     vcd_s2 <= vcd_s1;
end
wire       vic_on = go_s2 && !map_edit;
wire [8:0] vt     = 9'd300 - vcd_s2;                 // frames since it started: 0 .. 300 (stays at 300)

// ---- the result, frozen the moment the screen starts ----
// Scores keep updating while the match is on; once go_s2 is high they stop,
// so a score that changes (or is cleared) afterwards can't reach the screen.
reg       lost    = 1'b0;                            // 1 = this board's player lost the match
reg [2:0] fin_me  = 3'd0, fin_two = 3'd0;
always @(posedge pixclk)
    if (!go_s2) begin
        lost    <= (my_score_p != 3'd5);
        fin_me  <= my_score_p;
        fin_two <= two_score_p;
    end
wire [2:0] me_final  = lost ? fin_me : 3'd5;         // the winner always has 5
wire [2:0] two_final = lost ? 3'd5   : fin_two;
wire [2:0] p1_final  = player ? two_final : me_final;
wire [2:0] p2_final  = player ? me_final  : two_final;
wire       p2_won    = lost ^ player;                // P1 board lost, or P2 board won

// ---- light rays: 16 sectors of 22.5 deg round (720, 480), alternating light / dark ----
wire signed [11:0] rdx = $signed({1'b0, nx})     - 12'sd720;
wire signed [11:0] rdy = $signed({1'b0, curr_y}) - 12'sd480;
wire [11:0] ra = rdx[11] ? -rdx : rdx;               // |dx|
wire [11:0] rb = rdy[11] ? -rdy : rdy;               // |dy|
wire r1 = ((rb << 2) + rb) > (ra << 1);              // steeper than ~22.5 deg (tan = 0.4)
wire r2 = rb > ra;                                   // steeper than 45 deg
wire r3 = (rb << 1) > ((ra << 2) + ra);              // steeper than ~67.5 deg (tan = 2.5)
wire ray = r1 ^ r2 ^ r3 ^ rdx[11] ^ rdy[11];         // flips at every sector edge

// ---- "VICTORY" zoom: 4 sizes centred on (720, 176), one shown at a time ----
wire v1, v2, v3, v4, v4s;
bar_text #(.X0(664), .Y0(168), .SH(1), .LEN(7)) t_v1  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v1));
bar_text #(.X0(608), .Y0(160), .SH(2), .LEN(7)) t_v2  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v2));
bar_text #(.X0(496), .Y0(144), .SH(3), .LEN(7)) t_v3  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v3));
bar_text #(.X0(272), .Y0(112), .SH(4), .LEN(7)) t_v4  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v4));
bar_text #(.X0(288), .Y0(128), .SH(4), .LEN(7)) t_v4s (.str("VICTORY"), .x(nx), .y(curr_y), .on(v4s));

// ---- "DEFEAT": same place and size as the big VICTORY (6 letters, 768 px wide) ----
wire d1, d1s;
bar_text #(.X0(336), .Y0(112), .SH(4), .LEN(6)) t_d   (.str("DEFEAT"), .x(nx), .y(curr_y), .on(d1));
bar_text #(.X0(352), .Y0(128), .SH(4), .LEN(6)) t_ds  (.str("DEFEAT"), .x(nx), .y(curr_y), .on(d1s));

// ---- "P1 WINS 5:3" (score shown P1:P2, like the info bar), below the menu panel ----
wire [7:0]  fin_d1  = 8'h30 + {5'd0, p1_final};      // ASCII digits
wire [7:0]  fin_d2  = 8'h30 + {5'd0, p2_final};
wire [87:0] win_str = {"P", (p2_won ? "2" : "1"), " WINS ", fin_d1, ":", fin_d2};
wire w1, w1s;
bar_text #(.X0(368), .Y0(760), .SH(3), .LEN(11)) t_win  (.str(win_str), .x(nx), .y(curr_y), .on(w1));
bar_text #(.X0(376), .Y0(768), .SH(3), .LEN(11)) t_wins (.str(win_str), .x(nx), .y(curr_y), .on(w1s));

// ---- trophy: 16 x 16 cells, 0 = none, 1 = gold, 2 = highlight, 3 = dark gold ----
function [31:0] trophy_row;
    input [3:0] r;
    case (r)
        4'd0 : trophy_row = 32'h05555550;   // ..GGGGGGGGGGGG..
        4'd1 : trophy_row = 32'h56955575;   // GGGHHGGGGGGGGDGG
        4'd2 : trophy_row = 32'h46955571;   // G.GHHGGGGGGGGD.G
        4'd3 : trophy_row = 32'h46955571;   // G.GHHGGGGGGGGD.G
        4'd4 : trophy_row = 32'h16955574;   // .GGHHGGGGGGGGDG.
        4'd5 : trophy_row = 32'h019555C0;   // ...GHGGGGGGGD...
        4'd6 : trophy_row = 32'h00655700;   // ....GHGGGGGD....
        4'd7 : trophy_row = 32'h00155C00;   // .....GGGGGD.....
        4'd8 : trophy_row = 32'h00057000;   // ......GGGD......
        4'd9 : trophy_row = 32'h0001C000;   // .......GD.......
        4'd10: trophy_row = 32'h0001C000;   // .......GD.......
        4'd11: trophy_row = 32'h00057000;   // ......GGGD......
        4'd12: trophy_row = 32'h00555700;   // ....GGGGGGGD....
        4'd13: trophy_row = 32'h03FFFFC0;   // ...DDDDDDDDDD...
        4'd14: trophy_row = 32'h03D557C0;   // ...DDGGGGGGDD...
        default: trophy_row = 32'h03FFFFC0; // ...DDDDDDDDDD...
    endcase
endfunction

// ---- trophy cracks: 3 bits per cell, the stage (1 .. 5) it turns black at, 0 = never ----
//      (picture: G = gold that never cracks, digit = crack stage, . = no trophy)
function [47:0] trophy_crack;
    input [3:0] r;
    case (r)
        4'd0 : trophy_crack = 48'h000001000000;   // ..GGGGG1GGGGGG..
        4'd1 : trophy_crack = 48'h000011018140;   // GGGGGG21GG3GG5GG
        4'd2 : trophy_crack = 48'h0280C0403000;   // G.5GG3GG2GG3GG.G
        4'd3 : trophy_crack = 48'h000600400800;   // G.GG3GGG2GGG4G.G
        4'd4 : trophy_crack = 48'h004003000800;   // .GG4GGG3GGGG4GG.
        4'd5 : trophy_crack = 48'h000023028000;   // ...GGG43GG5GG...
        4'd6 : trophy_crack = 48'h000140800000;   // ....G5GG4GGG....
        4'd7 : trophy_crack = 48'h000000800000;   // .....GGG4GG.....
        4'd8 : trophy_crack = 48'h000004000000;   // ......G4GG......
        4'd9 : trophy_crack = 48'h000005000000;   // .......5G.......
        4'd10: trophy_crack = 48'h000000A00000;   // .......G5.......
        4'd11: trophy_crack = 48'h000005000000;   // ......G5GG......
        4'd12: trophy_crack = 48'h000000A00000;   // ....GGGG5GGG....
        4'd13: trophy_crack = 48'h000028000000;   // ...GGG5GGGGGG...
        4'd14: trophy_crack = 48'h000000140000;   // ...GGGGGG5GGG...
        default: trophy_crack = 48'h000000000000; // ...GGGGGGGGGG...
    endcase
endfunction

// ---- whole trophy: grows 4 px cells (64 px), then 8 (128 px), then 16 (256 px), centred on (720, 480)
//      VICTORY: appears at vt 45 and stays.  DEFEAT: appears at vt 20, cracks from vt 60,
//      shakes from vt 100 and bursts at vt 120.
wire [8:0]  tg       = lost ? (vt - 9'd20) : (vt - 9'd45);    // frames since it appeared
wire        tro_show = lost ? (vt >= 9'd20 && vt < 9'd120) : (vt >= 9'd45);
wire [2:0]  tsh      = (tg < 9'd6) ? 3'd2 : (tg < 9'd12) ? 3'd3 : 3'd4;
wire [2:0]  dstage   = (vt >= 9'd108) ? 3'd5 : (vt >= 9'd96) ? 3'd4 : (vt >= 9'd84) ? 3'd3 :
                       (vt >= 9'd72)  ? 3'd2 : (vt >= 9'd60) ? 3'd1 : 3'd0;
wire [11:0] shake    = (lost && vt >= 9'd100) ? (vt[1] ? 12'd4 : 12'hFFC) : 12'd0;   // +4 / -4 px
wire [11:0] tx   = {1'b0, nx}     - (12'd720 - (12'd8 << tsh)) - shake;   // left of the box = 0, negative wraps
wire [11:0] ty   = {1'b0, curr_y} - (12'd480 - (12'd8 << tsh));
wire [11:0] tcol = tx >> tsh;
wire [11:0] trow = ty >> tsh;
wire [31:0] trw  = trophy_row(trow[3:0]);
wire [47:0] tcw  = trophy_crack(trow[3:0]);
wire        tin  = (tcol < 12'd16) && (trow < 12'd16);
wire [1:0]  tpx  = tin ? trw[(5'd15 - tcol[3:0]) * 2 +: 2] : 2'd0;
wire [2:0]  tck  = tcw[(5'd15 - tcol[3:0]) * 3 +: 3];
wire        tcr  = lost && (tck != 3'd0) && (tck <= dstage);

// ---- DEFEAT burst: the trophy breaks into 16 pieces of 4 x 4 cells (64 x 64 px).
//      Piece k = row k[3:2], column k[1:0] of the trophy. Each flies at its own speed
//      (in 1/4 px per frame) and falls: x = x0 + vx t / 4,  y = y0 + vy t / 4 + t^2 / 8.
//      Runs 2 pixels ahead (nx2) through 2 registers so the lookup has a clock to itself.
function signed [7:0] dvx;                           // 1/4 px per frame
    input [3:0] k;
    case (k)
        4'd0 : dvx = -23;  4'd1 : dvx =  -4;  4'd2 : dvx =   4;  4'd3 : dvx =  23;
        4'd4 : dvx = -18;  4'd5 : dvx = -11;  4'd6 : dvx =   8;  4'd7 : dvx =  16;
        4'd8 : dvx = -13;  4'd9 : dvx =  -6;  4'd10: dvx =   1;  4'd11: dvx =  20;
        4'd12: dvx = -20;  4'd13: dvx =  -1;  4'd14: dvx =   6;  default: dvx = 13;
    endcase
endfunction
function signed [7:0] dvy;                           // 1/4 px per frame, negative = up
    input [3:0] k;
    case (k)
        4'd0 : dvy = -24;  4'd1 : dvy = -21;  4'd2 : dvy = -18;  4'd3 : dvy = -24;
        4'd4 : dvy = -14;  4'd5 : dvy = -11;  4'd6 : dvy = -18;  4'd7 : dvy = -14;
        4'd8 : dvy =  -5;  4'd9 : dvy = -11;  4'd10: dvy =  -8;  4'd11: dvy =  -5;
        4'd12: dvy =  -5;  4'd13: dvy =  -2;  4'd14: dvy =   2;  default: dvy = -5;
    endcase
endfunction

wire        bursting = vic_on && lost && (vt >= 9'd120);
wire [8:0]  pt9      = vt - 9'd120;                  // frames since the burst: 0 .. 180
reg  [7:0]  bt_t     = 8'd0;                         // t, and t^2 / 8 (gravity), shared by all pieces
reg  [12:0] bt_t2    = 13'd0;
wire [15:0] bt_sq    = pt9[7:0] * pt9[7:0];
always @(posedge pixclk) begin
    bt_t  <= pt9[7:0];
    bt_t2 <= bt_sq[15:3];
end

wire [10:0] nx2 = curr_x + 11'd2;                    // 2 pixels ahead: 2 register stages below
wire [15:0] dp_on;
wire [95:0] dp_lx, dp_ly;                            // position inside each piece, 6 bits each
genvar q;
generate
    for (q = 0; q < 16; q = q + 1) begin : g_dpiece
        reg signed [13:0] qx = 14'sd0, qy = 14'sd0;  // top-left of piece q (changes once a frame)
        always @(posedge pixclk) begin
            qx <= 14'sd592 + (q % 4) * 64 + ((dvx(q) * $signed({1'b0, bt_t})) >>> 2);
            qy <= 14'sd352 + (q / 4) * 64 + ((dvy(q) * $signed({1'b0, bt_t})) >>> 2) + $signed({1'b0, bt_t2});
        end
        wire [13:0] ddx = {3'd0, nx2}    - qx;        // negative wraps to a big number,
        wire [13:0] ddy = {3'd0, curr_y} - qy;        // so one "< 64" test covers both sides
        assign dp_on[q] = (ddx < 14'd64) && (ddy < 14'd64);
        assign dp_lx[q*6 +: 6] = ddx[5:0];
        assign dp_ly[q*6 +: 6] = ddy[5:0];
    end
endgenerate

// first piece under this pixel (lowest number wins), then its trophy cell
reg       dp_hit;
reg [3:0] dp_k;
reg [5:0] dp_x, dp_y;
integer   j;
always @* begin
    dp_hit = 1'b0; dp_k = 4'd0; dp_x = 6'd0; dp_y = 6'd0;
    for (j = 15; j >= 0; j = j - 1)
        if (dp_on[j]) begin
            dp_hit = 1'b1; dp_k = j[3:0]; dp_x = dp_lx[j*6 +: 6]; dp_y = dp_ly[j*6 +: 6];
        end
end

reg       pc_hit = 1'b0;                             // stage 1: which trophy cell
reg [3:0] pc_col = 4'd0, pc_row = 4'd0;
always @(posedge pixclk) begin
    pc_hit <= bursting && dp_hit;
    pc_col <= {dp_k[1:0], dp_x[5:4]};
    pc_row <= {dp_k[3:2], dp_y[5:4]};
end
wire [31:0] pc_trw = trophy_row(pc_row);
wire [47:0] pc_tcw = trophy_crack(pc_row);
wire [1:0]  pc_px  = pc_hit ? pc_trw[(5'd15 - pc_col) * 2 +: 2] : 2'd0;
wire [2:0]  pc_ck  = pc_tcw[(5'd15 - pc_col) * 3 +: 3];

// ---- register everything so it lines up with curr_x ----
reg       ray_q = 1'b0, vtxt_q = 1'b0, vsh_q = 1'b0, wtxt_q = 1'b0, wsh_q = 1'b0;
reg       dtxt_q = 1'b0, dsh_q = 1'b0, tcr_q = 1'b0, pcr_q = 1'b0;
reg [1:0] tro_q = 2'd0, pce_q = 2'd0;
always @(posedge pixclk) begin
    ray_q  <= ray;
    vtxt_q <= !lost && ((vt >= 9'd20 && vt < 9'd26 && v1) ||
                        (vt >= 9'd26 && vt < 9'd32 && v2) ||
                        (vt >= 9'd32 && vt < 9'd38 && v3) ||
                        (vt >= 9'd38 && v4));
    vsh_q  <= !lost && (vt >= 9'd38) && v4s;
    dtxt_q <=  lost && (vt >= 9'd190) && d1;
    dsh_q  <=  lost && (vt >= 9'd190) && d1s;
    wtxt_q <= (lost ? (vt >= 9'd230) : (vt >= 9'd70)) && w1;
    wsh_q  <= (lost ? (vt >= 9'd230) : (vt >= 9'd70)) && w1s;
    tro_q  <= tro_show ? tpx : 2'd0;
    tcr_q  <= tro_show && tcr;
    pce_q  <= pc_px;                                 // stage 2 of the pieces
    pcr_q  <= pc_ck != 3'd0;                         // all cracks show once it has burst
end

// DEFEAT fades in through 4 reds, 6 frames each
wire [11:0] def_col = (vt < 9'd196) ? 12'h411 : (vt < 9'd202) ? 12'h833 :
                      (vt < 9'd208) ? 12'hB44 : 12'hE55;
wire [1:0]  gold_q  = (tro_q != 2'd0) ? tro_q : pce_q;      // whole trophy or a piece
wire        crk_q   = (tro_q != 2'd0) ? tcr_q : pcr_q;

// fade: half-dark scene, quarter-dark scene, then the rays (blue to win, red to lose)
wire [11:0] vic_bg  = (vt < 9'd10) ? ((scene_rgb >> 1) & 12'h777) :
                      (vt < 9'd20) ? ((scene_rgb >> 2) & 12'h333) :
                      lost ? (ray_q ? 12'h311 : 12'h200)
                           : (ray_q ? 12'h137 : 12'h014);
wire [11:0] vic_rgb = vtxt_q         ? 12'hFD3 :     // gold "VICTORY"
                      vsh_q          ? 12'h000 :
                      dtxt_q         ? def_col :     // red "DEFEAT"
                      dsh_q          ? 12'h000 :
                      wtxt_q         ? (lost ? 12'hDDD : 12'hFFF) :   // "P1 WINS 5:3"
                      wsh_q          ? 12'h000 :
                      (gold_q != 2'd0 && crk_q) ? 12'h111 :           // cracks
                      gold_q == 2'd1 ? 12'hFB0 :     // gold
                      gold_q == 2'd2 ? 12'hFF8 :     // highlight
                      gold_q == 2'd3 ? 12'hA60 :     // dark gold
                                       vic_bg;

assign on  = vic_on;
assign rgb = vic_rgb;

endmodule
