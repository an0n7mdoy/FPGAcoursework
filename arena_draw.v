`timescale 1ns / 1ps

// Arena background: tile_map lookup, tile ROMs, animated lava and edge shading.
// rgb is lined up with curr_x (like everything else drawcon layers).
module arena_draw (
    input         pixclk,
    input  [10:0] curr_x,
    input  [10:0] curr_y,
    input  [359:0] map,
    input         frame_start,              // one pulse per screen refresh (from drawcon)
    output [11:0] rgb
);

// ---------------- arena tiles ----------------
// tile_map runs with PIPE = 1 (an extra register stage, so its map lookups fit
// in one 106 MHz clock), so feed it the pixel THREE ahead. Its u / v come out one
// clock later (for curr_x + 2); the ROMs answer one clock after that, together
// with tile_type / in_map / raised / wall_nb, all for nx; the colour is then
// registered once more, so rgb lines up with curr_x. That last register keeps the
// shading apart from drawcon's layering: together they didn't fit in one clock.
localparam [1:0] FLOOR  = 2'd0,             // must match tile_map.v
                 SPIKE  = 2'd1,
                 LAVA   = 2'd2,
                 PUDDLE = 2'd3;

wire [1:0] tile_type;                       // for nx
wire       in_map;                          // for nx
wire [6:0] u, v;                            // position inside the tile, for curr_x + 2
wire [7:0] raised;                          // {N,S,W,E,NW,NE,SW,SE} neighbour isn't lava, for nx
wire [2:0] wall_nb;                         // {N,W,NW} neighbour is a spike wall, for nx

tile_map #(.PIPE(1)) tile_map_inst (
    .clk      (pixclk),
    .px       (curr_x + 11'd3),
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

reg [4:0]  refresh_cnt = 5'd0;
reg [4:0]  lava_f      = 5'd0;              // current frame, 0 .. LAVA_FRAMES-1
reg        lava_back   = 1'b0;              // 0 = playing forwards, 1 = backwards

always @(posedge pixclk) begin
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
//
// Split over two clocks so it fits at 106 MHz. Clock 1 (from u / v, a pixel
// early): how dark each possible edge would make this pixel. Clock 2: keep the
// darkest one whose neighbour is really there. Darkness only falls with
// distance, so the darkest edge is the nearest edge: same picture as before.
function [6:0] max7;
    input [6:0] a, b;
    max7 = (a > b) ? a : b;
endfunction
function [1:0] max2;
    input [1:0] a, b;
    max2 = (a > b) ? a : b;
endfunction
function [1:0] k_lava_at;                   // lava: 20 px band; c dithers the outermost step
    input [6:0] d;
    input       c;
    k_lava_at = (d < 7'd4)  ? 2'd3 :
                (d < 7'd9)  ? 2'd2 :
                (d < 7'd16) ? 2'd1 :
                (d < 7'd21) ? {1'b0, c} : 2'd0;
endfunction
function [1:0] k_wall_at;                   // wall shadow: 14 px
    input [6:0] d;
    input       c;
    k_wall_at = (d < 7'd3)  ? 2'd3 :
                (d < 7'd6)  ? 2'd2 :
                (d < 7'd10) ? 2'd1 :
                (d < 7'd14) ? {1'b0, c} : 2'd0;
endfunction

wire [6:0] eu  = 7'd79 - u;                 // distance to the tile's right edge
wire [6:0] ev  = 7'd79 - v;                 // distance to the tile's bottom edge
wire       chk = u[0] ^ v[0];               // checkerboard

// clock 1: registered, so lined up with tile_type / raised / the ROM data
reg [1:0] kl_n, kl_s, kl_w, kl_e, kl_nw, kl_ne, kl_sw, kl_se;   // lava edge on each side / corner
reg [1:0] kw_n, kw_w, kw_nw;                                    // wall to the N / W / NW
always @(posedge pixclk) begin
    kl_n  <= k_lava_at(v,  chk);
    kl_s  <= k_lava_at(ev, chk);
    kl_w  <= k_lava_at(u,  chk);
    kl_e  <= k_lava_at(eu, chk);
    kl_nw <= k_lava_at(max7(u,  v),  chk);
    kl_ne <= k_lava_at(max7(eu, v),  chk);
    kl_sw <= k_lava_at(max7(u,  ev), chk);
    kl_se <= k_lava_at(max7(eu, ev), chk);
    kw_n  <= k_wall_at(v, chk);
    kw_w  <= k_wall_at(u, chk);
    kw_nw <= k_wall_at(max7(u, v), chk);
end

// clock 2: lava darkens towards each raised neighbour. A diagonal neighbour only
// counts when both tiles beside it are lava (an outside corner of the arena).
wire r_n  = raised[7], r_s  = raised[6], r_w  = raised[5], r_e  = raised[4];
wire r_nw = raised[3], r_ne = raised[2], r_sw = raised[1], r_se = raised[0];

wire [1:0] k_lava = max2(max2(max2(r_n ? kl_n : 2'd0, r_s ? kl_s : 2'd0),
                              max2(r_w ? kl_w : 2'd0, r_e ? kl_e : 2'd0)),
                         max2(max2((r_nw && !r_n && !r_w) ? kl_nw : 2'd0,
                                   (r_ne && !r_n && !r_e) ? kl_ne : 2'd0),
                              max2((r_sw && !r_s && !r_w) ? kl_sw : 2'd0,
                                   (r_se && !r_s && !r_e) ? kl_se : 2'd0)));

// walls: shadow on the ground below a wall (wall to our N) and to its right
// (wall to our W), plus the corner off the wall's bottom-right tip.
wire w_n = wall_nb[2], w_w = wall_nb[1], w_nw = wall_nb[0];

wire [1:0] k_wall = max2(max2(w_n ? kw_n : 2'd0, w_w ? kw_w : 2'd0),
                         (w_nw && !w_n && !w_w) ? kw_nw : 2'd0);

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
reg [11:0] rgb_q = 12'h000;
always @(posedge pixclk) rgb_q <= in_map ? shaded_rgb : 12'h000;   // nx -> curr_x

assign rgb = rgb_q;

endmodule
