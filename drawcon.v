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
    input two_flashing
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

// ---------------- arena tiles ----------------
// tile_map runs with PIPE = 1 (an extra register stage, so its map lookups fit
// in one 106 MHz clock), so feed it the pixel TWO ahead. Its u / v come out one
// clock later, i.e. for nx, like the marble addresses; the ROMs answer one clock
// after that, together with tile_type / in_map / raised / wall_nb, all lined up
// with curr_x.
localparam [1:0] FLOOR  = 2'd0,             // must match tile_map.v
                 SPIKE  = 2'd1,
                 LAVA   = 2'd2,
                 PUDDLE = 2'd3;

wire [1:0] tile_type;                       // for curr_x
wire       in_map;                          // for curr_x
wire [6:0] u, v;                            // position inside the tile, for nx
wire [7:0] raised;                          // {N,S,W,E,NW,NE,SW,SE} neighbour isn't lava, for curr_x
wire [2:0] wall_nb;                         // {N,W,NW} neighbour is a spike wall, for curr_x

tile_map #(.PIPE(1)) tile_map_inst (
    .clk      (pixclk),
    .px       (curr_x + 11'd2),
    .py       (curr_y),
    .tile_type(tile_type),
    .in_map   (in_map),
    .raised   (raised),
    .wall_nb  (wall_nb),
    .u        (u),
    .v        (v),
    .map      (map)
);

// ---- lava frame counter: advance every LAVA_N screen refreshes ----
// vga.v holds curr_y at 0 during vertical blanking, so curr_y falling back
// to 0 happens once per frame, right after the last visible line.
localparam [4:0] LAVA_FRAMES = 5'd20;       // frames stacked in LAVA.coe (80 x 1600)
localparam [4:0] LAVA_N      = 5'd10;       // refreshes per frame: 60 Hz / 10 = 6 frames a second

reg [10:0] prev_y;
reg [4:0]  refresh_cnt = 5'd0;
reg [4:0]  lava_f      = 5'd0;              // current frame, 0 .. LAVA_FRAMES-1
reg        lava_back   = 1'b0;              // 0 = playing forwards, 1 = backwards
wire       frame_start = (prev_y != 11'd0) && (curr_y == 11'd0);

always @(posedge pixclk) begin
    prev_y <= curr_y;
    if (frame_start) begin
        if (refresh_cnt == LAVA_N - 1) begin
            refresh_cnt <= 5'd0;
            // ping-pong: 0,1,..,18,19,18,..,1,0,1,..  never jumps from 19 to 0
            if (!lava_back) begin
                if (lava_f == LAVA_FRAMES - 1) begin
                    lava_back <= 1'b1;          // reached the last frame: turn round
                    lava_f    <= lava_f - 5'd1;
                end else
                    lava_f    <= lava_f + 5'd1;
            end else begin
                if (lava_f == 5'd0) begin
                    lava_back <= 1'b0;          // back at the first frame: turn round
                    lava_f    <= 5'd1;
                end else
                    lava_f    <= lava_f - 5'd1;
            end
        end else
            refresh_cnt <= refresh_cnt + 5'd1;
    end
end


// ---- ROM addresses (multiplies by constants done as shifts + adds) ----
// x80 = <<6 + <<4
wire [10:0] lava_v    = {4'd0, v} + ({6'd0, lava_f} << 6) + ({6'd0, lava_f} << 4);  // v + 80*f      (0..1599)
wire [12:0] tile_addr = ({6'd0, v} << 6) + ({6'd0, v} << 4) + {6'd0, u};            // v*80 + u      (0..6399)
wire [16:0] lava_addr = ({6'd0, lava_v} << 6) + ({6'd0, lava_v} << 4) + {10'd0, u}; // (v+80f)*80+u  (0..127999)

// ---- tile ROMs (Block Memory Generator, single-port ROM, 12 bit, latency 1) ----
wire [11:0] floor_pix, lava_pix, pud_pix, spike_pix;

floor_rom  floor_inst  (.clka(pixclk), .addra(tile_addr), .douta(floor_pix));
lava_rom   lava_inst   (.clka(pixclk), .addra(lava_addr), .douta(lava_pix));
ice_rom ice_inst (.clka(pixclk), .addra(tile_addr), .douta(pud_pix));
wall_rom  wall_inst  (.clka(pixclk), .addra(tile_addr), .douta(spike_pix));

// ---- layering: base (floor or lava), then overlay (puddle or spike), 000 = see-through ----
wire [11:0] base_rgb = (tile_type == LAVA)   ? lava_pix  : floor_pix;
wire [11:0] over_rgb = (tile_type == PUDDLE) ? pud_pix   :
                       (tile_type == SPIKE)  ? spike_pix : 12'h000;
wire [11:0] tile_rgb = (over_rgb != 12'h000) ? over_rgb  : base_rgb;

// ---- edge shading: colour shifts only, no memory ----
// Lava darkens in a 20 px band wherever it touches a tile that isn't lava, so
// the arena looks raised above it. Spike walls cast a 14 px shadow onto the
// ground on their south and east sides (light from the top-left). Both read
// the live map, so tiles placed with the map editor are shaded next frame.
reg [6:0] u_q, v_q;                         // u, v lined up with tile_type and the ROM data
always @(posedge pixclk) begin
    u_q <= u;
    v_q <= v;
end

wire [6:0] eu  = 7'd79 - u_q;               // distance to the tile's right edge
wire [6:0] ev  = 7'd79 - v_q;               // distance to the tile's bottom edge
wire       chk = u_q[0] ^ v_q[0];           // checkerboard: dithers the outermost step
localparam [6:0] FAR = 7'd127;              // "no edge on this side"

function [6:0] min7;
    input [6:0] a, b;
    min7 = (a < b) ? a : b;
endfunction
function [6:0] max7;
    input [6:0] a, b;
    max7 = (a > b) ? a : b;
endfunction

// lava: distance to the nearest raised edge. A diagonal neighbour only counts
// when both tiles beside it are lava (an outside corner of the arena).
wire r_n  = raised[7], r_s  = raised[6], r_w  = raised[5], r_e  = raised[4];
wire r_nw = raised[3], r_ne = raised[2], r_sw = raised[1], r_se = raised[0];

wire [6:0] dl_side = min7(min7(r_n ? v_q : FAR, r_s ? ev : FAR),
                          min7(r_w ? u_q : FAR, r_e ? eu : FAR));
wire [6:0] dl_diag = min7(min7((r_nw && !r_n && !r_w) ? max7(u_q, v_q) : FAR,
                               (r_ne && !r_n && !r_e) ? max7(eu,  v_q) : FAR),
                          min7((r_sw && !r_s && !r_w) ? max7(u_q, ev)  : FAR,
                               (r_se && !r_s && !r_e) ? max7(eu,  ev)  : FAR));
wire [6:0] dl      = min7(dl_side, dl_diag);
wire [1:0] k_lava  = (dl < 7'd4)  ? 2'd3 :
                     (dl < 7'd9)  ? 2'd2 :
                     (dl < 7'd16) ? 2'd1 :
                     (dl < 7'd21) ? {1'b0, chk} : 2'd0;

// walls: shadow on the ground below a wall (wall to our N) and to its right
// (wall to our W), plus the corner off the wall's bottom-right tip.
wire w_n = wall_nb[2], w_w = wall_nb[1], w_nw = wall_nb[0];

wire [6:0] dw      = min7(min7(w_n ? v_q : FAR, w_w ? u_q : FAR),
                          (w_nw && !w_n && !w_w) ? max7(u_q, v_q) : FAR);
wire [1:0] k_wall  = (dw < 7'd3)  ? 2'd3 :
                     (dw < 7'd6)  ? 2'd2 :
                     (dw < 7'd10) ? 2'd1 :
                     (dw < 7'd14) ? {1'b0, chk} : 2'd0;

// lava takes the darker of the two; floor and puddles only get the wall shadow
wire [1:0] kl      = (tile_type == LAVA)  ? k_lava : 2'd0;
wire [1:0] kw      = (tile_type != SPIKE) ? k_wall : 2'd0;
wire [1:0] k_shade = (kl > kw) ? kl : kw;

// darken one 4-bit channel: k = 0 none, 1 to 3/4, 2 to 1/2, 3 to 1/4
function [3:0] dk;
    input [3:0] c;
    input [1:0] k;
    case (k)
        2'd0:    dk = c;
        2'd1:    dk = c - (c >> 2);
        2'd2:    dk = c >> 1;
        default: dk = c >> 2;
    endcase
endfunction

wire [11:0] shaded_rgb = {dk(tile_rgb[11:8], k_shade),
                          dk(tile_rgb[7:4],  k_shade),
                          dk(tile_rgb[3:0],  k_shade)};

// outside the arena: black (the information bar is drawn separately below)
wire [11:0] bg_rgb   = in_map ? shaded_rgb : 12'h000;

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
    .player(player)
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
    .on (menu_on)
);

// ---------------- map config: "board not connected" warning ----------------
// Light red text on a half-transparent dark band in the middle of the arena,
// only while map config is open and no PCB is plugged into either board.
// Two 32 px lines centred on x = 720; band x 392 - 1047, y 440 - 551
// (stays between the start-position marbles at x 200 and 1230).
wire w1_on, w2_on, w1_sh, w2_sh;
bar_text #(.X0(416), .Y0(456), .SH(2), .LEN(19)) t_w1   (.str("CONFIGURATION BOARD"), .x(nx), .y(curr_y), .on(w1_on));
bar_text #(.X0(512), .Y0(504), .SH(2), .LEN(13)) t_w2   (.str("NOT CONNECTED"),       .x(nx), .y(curr_y), .on(w2_on));
bar_text #(.X0(418), .Y0(458), .SH(2), .LEN(19)) t_w1_s (.str("CONFIGURATION BOARD"), .x(nx), .y(curr_y), .on(w1_sh));
bar_text #(.X0(514), .Y0(506), .SH(2), .LEN(13)) t_w2_s (.str("NOT CONNECTED"),       .x(nx), .y(curr_y), .on(w2_sh));
wire warn_box = (nx >= 11'd392) && (nx < 11'd1048) && (curr_y >= 11'd440) && (curr_y < 11'd552);

reg warn_txt_q = 1'b0, warn_sh_q = 1'b0, warn_box_q = 1'b0;   // registered: line up with curr_x
always @(posedge pixclk) begin
    warn_txt_q <= w1_on | w2_on;
    warn_sh_q  <= w1_sh | w2_sh;
    warn_box_q <= warn_box;
end

// ---------------- map config: advancement-style toast (top right) ----------------
// Box x 904 - 1423, y 116 - 195: 1 px black outline, 3 px grey border, dark body.
// Down-arrow ring icon (menu_icon from pause_menu.v), yellow title, white line under it.
// Slides in from the right when map config opens: everything is drawn at x + slide,
// and slide drops from 520 to 0 by 40 px a frame (13 frames, about 0.2 s).
// Box x 840 - 1423, y 116 - 195: 1 px outline, 3 px border, see-through body.
// Down-arrow ring icon (menu_icon from pause_menu.v), yellow title, white line under it.
wire [10:0] xs = nx;                                         // toast is drawn in place, no slide-in

wire t_box = (xs >= 11'd840) && (xs < 11'd1424) && (curr_y >= 11'd116) && (curr_y < 11'd196);
wire t_mid = (xs >= 11'd841) && (xs < 11'd1423) && (curr_y >= 11'd117) && (curr_y < 11'd195);  // inside the outline
wire t_in  = (xs >= 11'd844) && (xs < 11'd1420) && (curr_y >= 11'd120) && (curr_y < 11'd192);  // inside the border

wire t_icon, t_ttl, t_sub, t_ttl_sh, t_sub_sh;
menu_icon #(.X0(852), .Y0(132), .KIND(2)) t_ic (.x(xs), .y(curr_y), .on(t_icon));
bar_text #(.X0(912), .Y0(136), .SH(1), .LEN(31)) t_tt   (.str("MAP CONFIGURATION MENU ENTERED!"), .x(xs), .y(curr_y), .on(t_ttl));
bar_text #(.X0(912), .Y0(164), .SH(1), .LEN(25)) t_sb   (.str("PRESS BUTTON DOWN TO EXIT"),       .x(xs), .y(curr_y), .on(t_sub));
bar_text #(.X0(914), .Y0(138), .SH(1), .LEN(31)) t_tt_s (.str("MAP CONFIGURATION MENU ENTERED!"), .x(xs), .y(curr_y), .on(t_ttl_sh));
bar_text #(.X0(914), .Y0(166), .SH(1), .LEN(25)) t_sb_s (.str("PRESS BUTTON DOWN TO EXIT"),       .x(xs), .y(curr_y), .on(t_sub_sh));

reg t_box_q = 1'b0, t_mid_q = 1'b0, t_in_q = 1'b0;
reg t_icon_q = 1'b0, t_ttl_q = 1'b0, t_sub_q = 1'b0, t_sh_q = 1'b0;
always @(posedge pixclk) begin
    t_box_q  <= t_box;   t_mid_q <= t_mid;   t_in_q  <= t_in;
    t_icon_q <= t_icon;  t_ttl_q <= t_ttl;   t_sub_q <= t_sub;
    t_sh_q   <= t_ttl_sh | t_sub_sh;
end

//wire [11:0] toast_rgb = t_icon_q ? 12'hFFF :       // icon
//                        t_ttl_q  ? 12'hFF5 :       // yellow title, like "Advancement Made!"
//                        t_sub_q  ? 12'hFFF :       // white line
//                        t_sh_q   ? 12'h000 :       // text shadows
//                        t_in_q   ? 12'h222 :       // dark body
//                        t_mid_q  ? 12'h666 :       // grey border
//                                   12'h000;        // black outline









// ================= Round end: the loser's marble cracks, then breaks into pieces =================
// round_cd comes from game_top's clock: sync it into pixclk like the lives and score.
reg [6:0] rcd_s1 = 7'd0, rcd_s2 = 7'd0;
always @(posedge pixclk) begin
    rcd_s1 <= round_cd;
    rcd_s2 <= rcd_s1;
end

wire       round_end = (rcd_s2 != 7'd0);
wire [6:0] bt        = 7'd120 - rcd_s2; //(break time)             // frames since the round ended: 0 .. 119
wire       lose_me   = round_end && (my_lives_p  == 2'd0);
wire       lose_two  = round_end && (two_lives_p == 2'd0);
wire       cracking  = (bt < 7'd40);                 // 0 .. 39: cracks grow
wire       broken    = !cracking;                    // 40 .. : marble gone
wire [2:0] stage     = bt[5:3] + 3'd1;               // crack stage 1 .. 5 (8 frames each)

// ---- cracks: 12 x 12 grid over the 48 x 48 sprite (4 px cells, like a block's pixels);
//      each cell holds the stage it cracks at (0 = never) ----
function [35:0] crack_row;
    input [3:0] r;
    case (r)
        4'd0 : crack_row = 36'b000000000000000101000000000000000000;
        4'd1 : crack_row = 36'b000000000000100000000000000000100000;
        4'd2 : crack_row = 36'b000000000000100000000000000011000000;
        4'd3 : crack_row = 36'b000000000010000000000000011000000000;
        4'd4 : crack_row = 36'b000000011000010000000010010000000000;
        4'd5 : crack_row = 36'b000000011000000001001000000000000000;
        4'd6 : crack_row = 36'b100100000000000001001000000011100000;
        4'd7 : crack_row = 36'b101000000000011000000010011000000100;
        4'd8 : crack_row = 36'b000101000011000000000000010000000101;
        4'd9 : crack_row = 36'b000000100000000000000000101000000101;
        4'd10: crack_row = 36'b000000100000000000000101000000000000;
        4'd11: crack_row = 36'b000000000101000000000000000000000000;
        default: crack_row = 36'd0;
    endcase
endfunction

function [2:0] crack_at;                             // stage of the cell under sprite pixel (sx, sy)
    input [5:0] sx, sy;
    reg   [35:0] row;
    begin
        row      = crack_row(sy[5:2]);
        crack_at = row[(4'd11 - sx[5:2]) * 3 +: 3];
    end
endfunction

// my_sx / my_sy are for the next pixel (nx), like the sprite ROM address,
// so register the result to line it up with the ROM data
wire [2:0] my_ck  = crack_at(my_sx[5:0],  my_sy[5:0]);
wire [2:0] two_ck = crack_at(two_sx[5:0], two_sy[5:0]);
reg my_crack_q = 1'b0, two_crack_q = 1'b0;
always @(posedge pixclk) begin
    my_crack_q  <= lose_me  && cracking && (my_ck  != 3'd0) && (my_ck  <= stage);
    two_crack_q <= lose_two && cracking && (two_ck != 3'd0) && (two_ck <= stage);
end

// ---- 16 pieces: start at the loser's centre, fly out at a fixed speed each,
//      fall with gravity: x = cx + vx t,  y = cy + vy t + t^2 / 8 ----
function signed [11:0] pvx;                          // px per frame
    input [3:0] k;
    case (k)
        4'd0 : pvx =  3;  4'd1 : pvx =  3;  4'd2 : pvx =  3;  4'd3 : pvx =  2;
        4'd4 : pvx =  0;  4'd5 : pvx = -1;  4'd6 : pvx = -2;  4'd7 : pvx = -2;
        4'd8 : pvx = -4;  4'd9 : pvx = -3;  4'd10: pvx = -2;  4'd11: pvx = -1;
        4'd12: pvx =  0;  4'd13: pvx =  1;  4'd14: pvx =  3;  default: pvx = 3;
    endcase
endfunction
function signed [11:0] pvy;                          // px per frame, negative = up
    input [3:0] k;
    case (k)
        4'd0 : pvy = -2;  4'd1 : pvy =  0;  4'd2 : pvy =  1;  4'd3 : pvy =  1;
        4'd4 : pvy =  2;  4'd5 : pvy =  1;  4'd6 : pvy =  1;  4'd7 : pvy = -1;
        4'd8 : pvy = -3;  4'd9 : pvy = -4;  4'd10: pvy = -3;  4'd11: pvy = -4;
        4'd12: pvy = -5;  4'd13: pvy = -5;  4'd14: pvy = -5;  default: pvy = -3;
    endcase
endfunction

wire [10:0] lcx    = lose_me ? blkpos_x : twopos_x;  // where the loser was
wire [10:0] lcy    = lose_me ? blkpos_y : twopos_y;
wire        flying = (lose_me || lose_two) && broken && (bt < 7'd100);
wire [6:0]  pt     = bt - 7'd40;                     // frames since it broke: 0 .. 59
wire [11:0] pt2    = ({5'd0, pt} * {5'd0, pt}) >> 3; // gravity

wire [15:0] part_on;
genvar k;
generate
    for (k = 0; k < 16; k = k + 1) begin : g_part
        reg signed [11:0] px = 12'sd0, py = 12'sd0;  // top-left of piece k (changes once a frame)
        always @(posedge pixclk) begin
            px <= $signed({1'b0, lcx}) + pvx(k) * $signed({5'd0, pt}) - 12'sd4;
            py <= $signed({1'b0, lcy}) + pvy(k) * $signed({5'd0, pt}) + $signed(pt2) - 12'sd4;
        end
        wire [11:0] ddx = {1'b0, nx}     - px;       // negative wraps to a big number,
        wire [11:0] ddy = {1'b0, curr_y} - py;       // so one "< 8" test covers both sides
        assign part_on[k] = flying && (ddx < 12'd8) && (ddy < 12'd8);   // 8 x 8 px piece
    end
endgenerate

// three shades of the loser's colour, registered to line up with curr_x
reg [1:0] part_q = 2'd0;
always @(posedge pixclk)
    part_q <= |(part_on & 16'b1001_0010_0100_1001) ? 2'd1 :
              |(part_on & 16'b0010_0100_1001_0010) ? 2'd2 :
              |part_on                             ? 2'd3 : 2'd0;

wire [11:0] part_rgb = lose_me ? ((part_q == 2'd1) ? 12'h4AF : (part_q == 2'd2) ? 12'h27C : 12'h9DF)
                               : ((part_q == 2'd1) ? 12'hF55 : (part_q == 2'd2) ? 12'hA22 : 12'hFAA);
reg [11:0] out_rgb;









// ================= Game end: VICTORY screen (5 s) =================
// game_over / vic_cd come from game_top's clock: sync them like the scores.
reg       go_s1 = 1'b0, go_s2 = 1'b0;
reg [8:0] vcd_s1 = 9'd0, vcd_s2 = 9'd0;
always @(posedge pixclk) begin
    go_s1  <= game_over;  go_s2  <= go_s1;
    vcd_s1 <= vic_cd;     vcd_s2 <= vcd_s1;
end
wire       vic_on = go_s2 && !map_edit;
wire [8:0] vt     = 9'd300 - vcd_s2;                 // frames since it started: 0 .. 300 (stays at 300)

// ---- light rays: 16 sectors of 22.5 deg round (720, 480), alternating light / dark ----
wire signed [11:0] rdx = $signed({1'b0, nx})     - 12'sd720;
wire signed [11:0] rdy = $signed({1'b0, curr_y}) - 12'sd480;
wire [11:0] ra = rdx[11] ? -rdx : rdx;               // |dx|
wire [11:0] rb = rdy[11] ? -rdy : rdy;               // |dy|
wire r1 = ((rb << 2) + rb) > (ra << 1);              // steeper than ~22.5 deg (tan = 0.4)
wire r2 = rb > ra;                                   // steeper than 45 deg
wire r3 = (rb << 1) > ((ra << 2) + ra);              // steeper than ~67.5 deg (tan = 2.5)
wire ray = r1 ^ r2 ^ r3 ^ rdx[11] ^ rdy[11];         // flips at every sector edge

// ---- "VICTORY" zoom: 4 sizes centred on (720, 230), one shown at a time ----
wire v1, v2, v3, v4, v4s;
bar_text #(.X0(664), .Y0(222), .SH(1), .LEN(7)) t_v1  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v1));
bar_text #(.X0(608), .Y0(214), .SH(2), .LEN(7)) t_v2  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v2));
bar_text #(.X0(496), .Y0(198), .SH(3), .LEN(7)) t_v3  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v3));
bar_text #(.X0(272), .Y0(166), .SH(4), .LEN(7)) t_v4  (.str("VICTORY"), .x(nx), .y(curr_y), .on(v4));
bar_text #(.X0(288), .Y0(182), .SH(4), .LEN(7)) t_v4s (.str("VICTORY"), .x(nx), .y(curr_y), .on(v4s));

// ---- "P1 WINS 5:3" (score shown P1:P2, like the info bar) ----
wire        p2_won  = (p2_score == 3'd5);
wire [87:0] win_str = {"P", (p2_won ? "2" : "1"), " WINS ",
                       8'h30 + {5'd0, p1_score}, ":", 8'h30 + {5'd0, p2_score}};
wire w1, w1s;
bar_text #(.X0(368), .Y0(660), .SH(3), .LEN(11)) t_win  (.str(win_str), .x(nx), .y(curr_y), .on(w1));
bar_text #(.X0(376), .Y0(668), .SH(3), .LEN(11)) t_wins (.str(win_str), .x(nx), .y(curr_y), .on(w1s));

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

// grows: 4 px cells (64 px), then 8 (128 px), then 16 (256 px), always centred on (720, 480)
wire [2:0]  tsh  = (vt < 9'd51) ? 3'd2 : (vt < 9'd57) ? 3'd3 : 3'd4;
wire [11:0] tx   = {1'b0, nx}     - (12'd720 - (12'd8 << tsh));   // left of the box = 0, negative wraps
wire [11:0] ty   = {1'b0, curr_y} - (12'd480 - (12'd8 << tsh));
wire [11:0] tcol = tx >> tsh;
wire [11:0] trow = ty >> tsh;
wire [31:0] trw  = trophy_row(trow[3:0]);
wire [1:0]  tpx  = ((tcol < 12'd16) && (trow < 12'd16)) ? trw[(5'd15 - tcol[3:0]) * 2 +: 2] : 2'd0;

// ---- register everything so it lines up with curr_x ----
reg       ray_q = 1'b0, vtxt_q = 1'b0, vsh_q = 1'b0, wtxt_q = 1'b0, wsh_q = 1'b0;
reg [1:0] tro_q = 2'd0;
always @(posedge pixclk) begin
    ray_q  <= ray;
    vtxt_q <= (vt >= 9'd20 && vt < 9'd26 && v1) ||
              (vt >= 9'd26 && vt < 9'd32 && v2) ||
              (vt >= 9'd32 && vt < 9'd38 && v3) ||
              (vt >= 9'd38 && v4);
    vsh_q  <= (vt >= 9'd38) && v4s;
    wtxt_q <= (vt >= 9'd70) && w1;
    wsh_q  <= (vt >= 9'd70) && w1s;
    tro_q  <= (vt >= 9'd45) ? tpx : 2'd0;
end

// fade: half-dark scene, quarter-dark scene, then the blue rays
wire [11:0] vic_bg  = (vt < 9'd10) ? ((out_rgb >> 1) & 12'h777) :
                      (vt < 9'd20) ? ((out_rgb >> 2) & 12'h333) :
                      ray_q        ? 12'h137 : 12'h014;
wire [11:0] vic_rgb = vtxt_q        ? 12'hFD3 :      // gold "VICTORY"
                      vsh_q         ? 12'h000 :
                      wtxt_q        ? 12'hFFF :      // white "P1 WINS 5:3"
                      wsh_q         ? 12'h000 :
                      tro_q == 2'd1 ? 12'hFB0 :      // gold
                      tro_q == 2'd2 ? 12'hFF8 :      // highlight
                      tro_q == 2'd3 ? 12'hA60 :      // dark gold
                                      vic_bg;
                                      
                                      
                                      



// ================= dash afterimage trail =================
// 1. Position history, shifted once per screen frame.
//    Entry 0 = latest; entries 3 / 7 / 11 are used for the ghosts.
//    Frozen while paused or in map edit, so the ghosts don't slide onto the marble.
reg [10:0] my_hx [0:11], my_hy [0:11], two_hx [0:11], two_hy [0:11];
integer hi;
always @(posedge pixclk) begin
    if (frame_start && !dim && !map_edit) begin
        my_hx[0]  <= blkpos_x;  my_hy[0]  <= blkpos_y;
        two_hx[0] <= twopos_x;  two_hy[0] <= twopos_y;
        for (hi = 1; hi < 12; hi = hi + 1) begin
            my_hx[hi]  <= my_hx[hi-1];   my_hy[hi]  <= my_hy[hi-1];
            two_hx[hi] <= two_hx[hi-1];  two_hy[hi] <= two_hy[hi-1];
        end
    end
end

// 2. Circle test: is pixel (gpx,gpy) within radius^2 r2 of (gx,gy)?
//    Only within +-32 px, so each square is 6-bit x 6-bit.
function ghost_hit;
    input [10:0] gpx, gpy, gx, gy;
    input [9:0]  r2;
    reg signed [11:0] gdx, gdy;
    reg [5:0]  ax, ay;
    reg [12:0] d2;                       // 13 bits so the sum can't overflow
    begin
        gdx = $signed({1'b0, gpx}) - $signed({1'b0, gx});
        gdy = $signed({1'b0, gpy}) - $signed({1'b0, gy});
        ax  = gdx[11] ? -gdx[5:0] : gdx[5:0];
        ay  = gdy[11] ? -gdy[5:0] : gdy[5:0];
        d2  = ax * ax + ay * ay;
        ghost_hit = (gdx > -12'sd32) && (gdx < 12'sd32) &&
                    (gdy > -12'sd32) && (gdy < 12'sd32) && (d2 < {3'd0, r2});
    end
endfunction

// 3. When each ghost shows: ghost gk appears gk-1 ticks after the press and
//    goes once it catches up with the marble, gk ticks after the 40-tick dash ends.
function ghost_on;
    input [7:0] cd, gk;
    reg   [7:0] age;
    begin
        age      = 8'd180 - cd;
        ghost_on = (cd != 8'd0) && (age >= gk - 8'd1) && (age < gk + 8'd40);
    end
endfunction

wire trail_ok = !map_edit && !round_end;

// newest ghost r 21 | middle r 18 | oldest r 15
wire my_g1  = trail_ok && ghost_on(my_cd_p, 8'd4)   && ghost_hit(nx, curr_y, my_hx[3],   my_hy[3],   10'd441);
wire my_g2  = trail_ok && ghost_on(my_cd_p, 8'd8)   && ghost_hit(nx, curr_y, my_hx[7],   my_hy[7],   10'd324);
wire my_g3  = trail_ok && ghost_on(my_cd_p, 8'd12)  && ghost_hit(nx, curr_y, my_hx[11],  my_hy[11],  10'd225);
wire two_g1 = trail_ok && ghost_on(two_cd_p, 8'd4)  && ghost_hit(nx, curr_y, two_hx[3],  two_hy[3],  10'd441);
wire two_g2 = trail_ok && ghost_on(two_cd_p, 8'd8)  && ghost_hit(nx, curr_y, two_hx[7],  two_hy[7],  10'd324);
wire two_g3 = trail_ok && ghost_on(two_cd_p, 8'd12) && ghost_hit(nx, curr_y, two_hx[11], two_hy[11], 10'd225);

// one-clock delay, like my_in_q, to line up with the ROM-based bg_rgb
reg my_g1_q = 1'b0, my_g2_q = 1'b0, my_g3_q = 1'b0, two_g1_q = 1'b0, two_g2_q = 1'b0, two_g3_q = 1'b0;
always @(posedge pixclk) begin
    my_g1_q  <= my_g1;   my_g2_q  <= my_g2;   my_g3_q  <= my_g3;
    two_g1_q <= two_g1;  two_g2_q <= two_g2;  two_g3_q <= two_g3;
end

// 4. Shift-only colour mixing: a moved 1/2, 1/4 or 1/8 of the way to b, per channel
function [11:0] mix2; input [11:0] a, b;
    mix2 = ((a >> 1) & 12'h777) + ((b >> 1) & 12'h777);
endfunction
function [11:0] mix4; input [11:0] a, b;
    mix4 = a - ((a >> 2) & 12'h333) + ((b >> 2) & 12'h333);
endfunction
function [11:0] mix8; input [11:0] a, b;
    mix8 = a - ((a >> 3) & 12'h111) + ((b >> 3) & 12'h111);
endfunction

localparam [11:0] MY_GHOST  = 12'h48F;   // blue, matches the {B,B,R} tint
localparam [11:0] TWO_GHOST = 12'hF64;   // red, matches the {R,B,B} tint

// newest ghost wins where they overlap; your ghosts above the opponent's
wire [11:0] trail_rgb = my_g1_q  ? mix2(bg_rgb, MY_GHOST)  :
                        my_g2_q  ? mix4(bg_rgb, MY_GHOST)  :
                        my_g3_q  ? mix8(bg_rgb, MY_GHOST)  :
                        two_g1_q ? mix2(bg_rgb, TWO_GHOST) :
                        two_g2_q ? mix4(bg_rgb, TWO_GHOST) :
                        two_g3_q ? mix8(bg_rgb, TWO_GHOST) :
                                   bg_rgb;
// ================= end of dash afterimage trail =================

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
    else if (part_q != 0)  out_rgb = part_rgb;                         // flying pieces on top
    else if (my_opaque)    out_rgb = my_crack_q  ? 12'h111 : (my_lit  ? bright(my_roll)  : my_roll);  // black cracks
    else if (two_opaque)   out_rgb = two_crack_q ? 12'h111 : (two_lit ? bright(two_roll) : two_roll);
    else                   out_rgb = trail_rgb;
end



// Paused: the menu at full brightness on top, everything else at half brightness
wire [11:0] game_rgb = (vic_on && !in_bar) ? vic_rgb : out_rgb;
wire [11:0] dimmed   = (game_rgb >> 1) & 12'h777;
wire [11:0] quarter  = (game_rgb >> 2) & 12'h333;

wire [11:0] warn_rgb = warn_txt_q ? 12'hF66 :        // light red text
                       warn_sh_q  ? 12'h000 :        // text shadow
                                    dimmed;          // see-through dark band

// Advancement toast: text and icon solid, everything else see-through
wire [11:0] toast_rgb = t_icon_q ? 12'hFFF :         // icon
                        t_ttl_q  ? 12'hFF5 :         // yellow title
                        t_sub_q  ? 12'hFFF :         // white line
                        t_sh_q   ? 12'h000 :         // text shadows
                        t_in_q   ? dimmed  :         // body: tiles at half brightness (50% black over them)
                        t_mid_q  ? dimmed + 12'h333 :// border: half tiles + half grey
                                   quarter;          // outline: tiles at a quarter, a darker edge

assign {draw_r, draw_g, draw_b} = (map_edit && t_box_q)              ? toast_rgb :
                                  (map_edit && !pcb_ok && warn_box_q) ? warn_rgb  :
                                  dim ? (menu_on ? menu_rgb : dimmed) : game_rgb;

endmodule