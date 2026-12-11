`timescale 1ns / 1ps

module drawcon #(
    parameter [11:0] KEY = 12'h000          // transparent colour in the sprite
)(
    input        pixclk,                    // NEW: same clock as the VGA / BRAM
    input        player,
    input  [10:0] blkpos_x,
    input  [10:0] blkpos_y,
    input  [10:0] twopos_x,
    input  [10:0] twopos_y,
    output [3:0] draw_r,
    output [3:0] draw_g,
    output [3:0] draw_b,
    input  [10:0] curr_x,
    input  [10:0] curr_y,
    // game state for info bar
    input  [1:0]  my_lives,
    input  [2:0]  my_score,
    input  [1:0]  two_lives,
    input  [2:0]  two_score,
    // dash:
    input [7:0] my_dash_cd,
    input [7:0] two_dash_cd,
    input [359:0] map,
    input dim,
    input map_edit,
    input [6:0] round_cd,
    input pcb_ok,
    input game_over,
    input [8:0] vic_cd,
    input flashing,
    input two_flashing,
    input eth_ok,                            // 1 = Ethernet link up (game_fsm not in S_LOST)
    input [1:0] speed
);

// ---------------- sprite addressing ----------------
// Sprite is 48x48, centred on the marble position.
// The BRAM has 1 clock of latency, so we look up the NEXT pixel (curr_x + 1)
// and register the "inside sprite" flags; data and flags then line up with
// curr_x on the following clock.


// next pixels x position
wire [10:0] nx = curr_x + 11'd1;

// my sprite x
wire signed [11:0] my_sx  = $signed({1'b0, nx})     - $signed({1'b0, blkpos_x}) + 12'sd24;
wire signed [11:0] my_sy  = $signed({1'b0, curr_y}) - $signed({1'b0, blkpos_y}) + 12'sd24;
wire signed [11:0] two_sx = $signed({1'b0, nx})     - $signed({1'b0, twopos_x}) + 12'sd24;
wire signed [11:0] two_sy = $signed({1'b0, curr_y}) - $signed({1'b0, twopos_y}) + 12'sd24;

// is the pixel inside balls radius??
wire my_in  = (my_sx  >= 0) && (my_sx  < 48) && (my_sy  >= 0) && (my_sy  < 48);
wire two_in = (two_sx >= 0) && (two_sx < 48) && (two_sy >= 0) && (two_sy < 48);

// sprite address = is pixel inside balls radius? yes = render marble(row*48 + col) : no = 0
wire [11:0] my_addr  = my_in  ? (my_sy[5:0]  * 12'd48 + my_sx[5:0])  : 12'd0;
wire [11:0] two_addr = two_in ? (two_sy[5:0] * 12'd48 + two_sx[5:0]) : 12'd0;

// sphere warp: arc-length position of each sprite pixel on the ball, signed 7-bit {wu, wv}
reg [13:0] warp [0:2303];
initial $readmemh("warp.mem", warp);

reg [13:0] my_w, two_w;
always @(posedge pixclk) begin
    my_w  <= warp[my_addr];                  // same address and 1-clock latency as the marble ROM
    two_w <= warp[two_addr];
end

// rolling: surface coordinate minus distance travelled (sign-extend 7 to 11 bits)
wire [10:0] my_tu  = {{4{my_w[13]}},  my_w[13:7]}  - blkpos_x;
wire [10:0] my_tv  = {{4{my_w[6]}},   my_w[6:0]}   - blkpos_y;
wire [10:0] two_tu = {{4{two_w[13]}}, two_w[13:7]} - twopos_x;
wire [10:0] two_tv = {{4{two_w[6]}},  two_w[6:0]}  - twopos_y;
// wobble: triangle wave 0..7..0 every 64 surface px, bends the square edges
function [10:0] wob;
    input [10:0] t;
    wob = t[5] ? {8'd0, ~t[4:2]} : {8'd0, t[4:2]};
endfunction

wire [10:0] my_bu  = my_tu  + wob(my_tv);
wire [10:0] my_bv  = my_tv  + wob(my_tu);
wire [10:0] two_bu = two_tu + wob(two_tv);
wire [10:0] two_bv = two_tv + wob(two_tu);
wire my_chk  = my_bu[4]  ^ my_bv[4];
wire two_chk = two_bu[4] ^ two_bv[4];

// delay the inside-the-box flags by one clock, to match the ROM's one-clock delay
reg my_in_q, two_in_q;
always @(posedge pixclk) begin
    my_in_q   <= my_in;
    two_in_q  <= two_in;

end

// ---------------- instantiate sprite ROM ----------------
wire [11:0] my_pix, two_pix;

marble marble_inst (
    .clka (pixclk), .addra(my_addr),  .douta(my_pix),
    .clkb (pixclk), .addrb(two_addr), .doutb(two_pix)
);

// ---------------- frame start ----------------
// vga.v holds curr_y at 0 during vertical blanking, so curr_y falling back
// to 0 happens once per frame, right after the last visible line.
reg  [10:0] prev_y;
always @(posedge pixclk) prev_y <= curr_y;
wire        frame_start = (prev_y != 11'd0) && (curr_y == 11'd0);

// ---------------- arena tiles (arena_draw.v) ----------------
wire [11:0] bg_rgb;
arena_draw arena_inst (
    .pixclk     (pixclk),
    .curr_x     (curr_x),
    .curr_y     (curr_y),
    .map        (map),
    .frame_start(frame_start),
    .rgb        (bg_rgb)
);

// ---------------sync speed------------------
// speed comes from the 50 MHz clock: two flip-flops in pixclk first,
// then 0..2 -> 1..3 lit bars
reg [1:0] spd_s1 = 2'd1, spd_s2 = 2'd1;
always @(posedge pixclk) begin
    spd_s1 <= speed;
    spd_s2 <= spd_s1;
end
wire [1:0] spd_bars = spd_s2 + 2'd1;

// ---------------- information bar (top 100 px) ----------------
// Fed the next pixel like everything else; its colour output is registered,
// so it lines up with curr_x. in_bar uses curr_y, which is the same for the
// current and the next pixel.
wire [11:0] bar_rgb;
wire        in_bar = (curr_y < 11'd100);

// Lives and score are made in game_top's clk domain, but drawn in pixclk.
// Pass them through two flip-flops in pixclk first, so a value changing
// right on a pixclk edge can't upset the drawing logic (clock-domain crossing).
reg [25:0] stat_s1, stat_s2;
always @(posedge pixclk) begin
    stat_s1 <= {my_lives, my_score, two_lives, two_score, my_dash_cd, two_dash_cd};
    stat_s2 <= stat_s1;
end


// flash: sync both bits into pixclk, blink 4 frames on / 4 off (7.5 Hz)
reg [1:0] fl_s1, fl_s2;
reg [2:0] blink_cnt = 3'd0;
always @(posedge pixclk) begin
    fl_s1 <= {flashing, two_flashing};
    fl_s2 <= fl_s1;
    if (frame_start) blink_cnt <= blink_cnt + 3'd1;
end
wire my_lit  = fl_s2[1] && blink_cnt[2];
wire two_lit = fl_s2[0] && blink_cnt[2];

// each channel halfway to white: c/2 + 8, so it stays the same colour, just lighter
function [11:0] bright;
    input [11:0] p;
    bright = ((p >> 1) & 12'h777) | 12'h888;
endfunction

wire [1:0] my_lives_p  = stat_s2[25:24];
wire [2:0] my_score_p  = stat_s2[23:21];
wire [1:0] two_lives_p = stat_s2[20:19];
wire [2:0] two_score_p = stat_s2[18:16];
wire [7:0] my_cd_p  = stat_s2[15:8];
wire [7:0] two_cd_p = stat_s2[7:0];

// P1 is always the left-hand player (player = 0), P2 the right-hand one,
// so both boards show the same bar.
wire [1:0] p1_lives = player ? two_lives_p : my_lives_p;
wire [1:0] p2_lives = player ? my_lives_p  : two_lives_p;
wire [2:0] p1_score = player ? two_score_p : my_score_p;
wire [2:0] p2_score = player ? my_score_p  : two_score_p;
wire [7:0] p1_cd = player ? two_cd_p : my_cd_p;
wire [7:0] p2_cd = player ? my_cd_p  : two_cd_p;

info_bar info_bar_inst (
    .clk     (pixclk),
    .x       (nx),
    .y       (curr_y),
    .p1_lives(p1_lives),
    .p2_lives(p2_lives),
    .p1_score(p1_score),
    .p2_score(p2_score),
    .rgb     (bar_rgb),
    .p1_dash_cd(p1_cd),
    .p2_dash_cd(p2_cd),
    .player(player),
    .map_edit(map_edit)
);


// ---------------- pause menu (shown while dim = 1) ----------------
// Fed the next pixel like the info bar; rgb and on are registered, so they
// line up with curr_x.
wire [11:0] menu_rgb;
wire        menu_on;

pause_menu pause_menu_inst (
    .clk(pixclk),
    .x  (nx),
    .y  (curr_y),
    .rgb(menu_rgb),
    .on (menu_on),
    .speed(spd_bars)
);

// ---------------- map config overlays (edit_overlay.v) ----------------
wire        ovl_on;
wire [11:0] ovl_rgb;
wire [11:0] game_rgb;
edit_overlay overlay_inst (
    .pixclk   (pixclk),
    .nx       (nx),
    .curr_y   (curr_y),
    .map_edit (map_edit),
    .pcb_ok   (pcb_ok),
    .scene_rgb(game_rgb),
    .on       (ovl_on),
    .rgb      (ovl_rgb)
);

// ---------------- round end: marble cracks and breaks (round_end_fx.v) ----------------
wire        round_end, lose_me, lose_two, broken;
wire        my_crack_q, two_crack_q, part_on;
wire [11:0] part_rgb;
round_end_fx round_fx_inst (
    .pixclk     (pixclk),
    .nx         (nx),
    .curr_y     (curr_y),
    .round_cd   (round_cd),
    .my_lives_p (my_lives_p),
    .two_lives_p(two_lives_p),
    .blkpos_x   (blkpos_x),
    .blkpos_y   (blkpos_y),
    .twopos_x   (twopos_x),
    .twopos_y   (twopos_y),
    .my_sx      (my_sx[5:0]),
    .my_sy      (my_sy[5:0]),
    .two_sx     (two_sx[5:0]),
    .two_sy     (two_sy[5:0]),
    .round_end_o(round_end),
    .lose_me_o  (lose_me),
    .lose_two_o (lose_two),
    .broken_o   (broken),
    .my_crack   (my_crack_q),
    .two_crack  (two_crack_q),
    .part_on_o  (part_on),
    .part_rgb_o (part_rgb)
);

// ---------------- ball shadows: baked soft ROM ----------------
localparam signed [11:0] SH_DX = 12'sd8, SH_DY = 12'sd12;

// position inside the 64x40 shadow box, for the next pixel (like my_sx / my_sy)
wire signed [11:0] my_hx  = $signed({1'b0,nx})     - $signed({1'b0,blkpos_x}) - SH_DX + 12'sd32;
wire signed [11:0] my_hy  = $signed({1'b0,curr_y}) - $signed({1'b0,blkpos_y}) - SH_DY + 12'sd20;
wire signed [11:0] two_hx = $signed({1'b0,nx})     - $signed({1'b0,twopos_x}) - SH_DX + 12'sd32;
wire signed [11:0] two_hy = $signed({1'b0,curr_y}) - $signed({1'b0,twopos_y}) - SH_DY + 12'sd20;
wire my_hin  = (my_hx  >= 0) && (my_hx  < 64) && (my_hy  >= 0) && (my_hy  < 40);
wire two_hin = (two_hx >= 0) && (two_hx < 64) && (two_hy >= 0) && (two_hy < 40);

// row*64 + col is just {row, col}: no multiplier. Entry 0 is a clear corner, so 0 = no shadow.
wire [11:0] my_haddr  = my_hin  ? {my_hy[5:0],  my_hx[5:0]}  : 12'd0;
wire [11:0] two_haddr = two_hin ? {two_hy[5:0], two_hx[5:0]} : 12'd0;

reg [1:0] shadow_rom [0:2559];
initial $readmemh("shadow.mem", shadow_rom);

reg [1:0] my_a = 2'd0, two_a = 2'd0;
always @(posedge pixclk) begin                  // 1-clock read, same as warp / marble
    my_a  <= shadow_rom[my_haddr];
    two_a <= shadow_rom[two_haddr];
end

wire [1:0] my_am  = (lose_me  && broken) ? 2'd0 : my_a;
wire [1:0] two_am = (lose_two && broken) ? 2'd0 : two_a;
wire [1:0] sh_a   = (my_am > two_am) ? my_am : two_am;   // overlap: darker wins

function [11:0] shade4; input [11:0] c; input [1:0] a;
    case (a)
        2'd3: shade4 = (c >> 2) & 12'h333;                          // inner core 25 %   (was 50 %)
        2'd2: shade4 = ((c >> 1) & 12'h777) + ((c >> 3) & 12'h111); // middle 62.5 %    (was 75 %)
        2'd1: shade4 = c - ((c >> 2) & 12'h333);                    // outer edge 75 %   (was 87.5 %)
        default: shade4 = c;
    endcase
endfunction

wire [11:0] bg_shaded = shade4(bg_rgb, sh_a);

// ---------------- dash afterimage trail (dash_trail.v) ----------------
wire [11:0] trail_rgb;
dash_trail trail_inst (
    .pixclk     (pixclk),
    .nx         (nx),
    .curr_y     (curr_y),
    .frame_start(frame_start),
    .dim        (dim),
    .map_edit   (map_edit),
    .round_end  (round_end),
    .blkpos_x   (blkpos_x),
    .blkpos_y   (blkpos_y),
    .twopos_x   (twopos_x),
    .twopos_y   (twopos_y),
    .my_cd_p    (my_cd_p),
    .two_cd_p   (two_cd_p),
    .bg_rgb     (bg_shaded),
    .rgb        (trail_rgb)
);

// ---------------- game end: VICTORY / DEFEAT (end_screen.v) ----------------
reg  [11:0] out_rgb;
wire        vic_on;
wire [11:0] vic_rgb;
end_screen end_screen_inst (
    .pixclk     (pixclk),
    .curr_x     (curr_x),
    .curr_y     (curr_y),
    .player     (player),
    .game_over  (game_over),
    .vic_cd     (vic_cd),
    .map_edit   (map_edit),
    .my_score_p (my_score_p),
    .two_score_p(two_score_p),
    .scene_rgb  (out_rgb),
    .on         (vic_on),
    .rgb        (vic_rgb)
);

// ---------------- "Ethernet cable not connected" warning (eth_warning.v) ----------------
// Only while the game is playing: not in map config, not paused, not on the end screen.
wire        eth_on;
wire [11:0] eth_rgb;
eth_warning eth_warn_inst (
    .pixclk   (pixclk),
    .nx       (nx),
    .curr_y   (curr_y),
    .eth_ok   (eth_ok),
    .show     (!map_edit && !dim && !vic_on),
    .scene_rgb(game_rgb),
    .on       (eth_on),
    .rgb      (eth_rgb)
);

// ---------------- layering ----------------
// Opponent tint: blue channel -> red, red channel -> green and blue
wire [11:0] my_blue = {my_pix[3:0],   my_pix[3:0],   my_pix[11:8]};    // {B, B, R}
wire [11:0] two_red = {two_pix[11:8], two_pix[3:0],  two_pix[3:0]};    // {R, B, B}

// marble pixel counts only if we're inside its box and the pixel isn't the transparent colour
wire my_opaque  = my_in_q  && (my_pix  != KEY) && !(lose_me  && broken);
wire two_opaque = two_in_q && (two_pix != KEY) && !(lose_two && broken);
wire [11:0] my_roll  = my_chk  ? my_blue  : ((my_blue  >> 1) & 12'h777);   // darken alternate squares
wire [11:0] two_roll = two_chk ? two_red : ((two_red >> 1) & 12'h777);


// priority chain. The info bar is always on top (marbles never cover it),
// then my marble, then the opponent, then the arena.
always @* begin
    if      (in_bar)       out_rgb = bar_rgb;
    else if (part_on)      out_rgb = part_rgb;                         // flying pieces on top
    else if (my_opaque)    out_rgb = my_crack_q  ? 12'h111 : (my_lit  ? bright(my_roll)  : my_roll);  // black cracks
    else if (two_opaque)   out_rgb = two_crack_q ? 12'h111 : (two_lit ? bright(two_roll) : two_roll);
    else                   out_rgb = trail_rgb;
end

// Game end screen over the arena (never over the info bar)
assign game_rgb = (vic_on && !in_bar) ? vic_rgb : out_rgb;

// Paused: the menu at full brightness on top, everything else at half brightness
wire [11:0] dimmed = (game_rgb >> 1) & 12'h777;

assign {draw_r, draw_g, draw_b} = ovl_on ? ovl_rgb :
                                  eth_on ? eth_rgb :
                                  dim    ? (menu_on ? menu_rgb : dimmed) : game_rgb;

endmodule
