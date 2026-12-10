`timescale 1ns / 1ps

// Dash afterimage trail: 3 fading ghosts behind each marble while it dashes,
// mixed over the arena colour bg_rgb. rgb is lined up with curr_x.
module dash_trail (
    input         pixclk,
    input  [10:0] nx,                       // next pixel (curr_x + 1)
    input  [10:0] curr_y,
    input         frame_start,
    input         dim,
    input         map_edit,
    input         round_end,
    input  [10:0] blkpos_x,
    input  [10:0] blkpos_y,
    input  [10:0] twopos_x,
    input  [10:0] twopos_y,
    input  [7:0]  my_cd_p,                  // dash cooldowns, already synced to pixclk
    input  [7:0]  two_cd_p,
    input  [11:0] bg_rgb,                   // arena colour under the ghosts
    output [11:0] rgb
);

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

assign rgb = trail_rgb;

endmodule
