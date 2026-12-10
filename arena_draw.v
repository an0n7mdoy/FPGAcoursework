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

assign rgb = bg_rgb;

endmodule
