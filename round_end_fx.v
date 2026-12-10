`timescale 1ns / 1ps

// Round end: the loser's marble cracks, then breaks into 16 flying pieces.
// All outputs are lined up with curr_x.
module round_end_fx (
    input         pixclk,
    input  [10:0] nx,                       // next pixel (curr_x + 1)
    input  [10:0] curr_y,
    input  [6:0]  round_cd,                 // game_top clock domain, synced here
    input  [1:0]  my_lives_p,               // already synced to pixclk
    input  [1:0]  two_lives_p,
    input  [10:0] blkpos_x,
    input  [10:0] blkpos_y,
    input  [10:0] twopos_x,
    input  [10:0] twopos_y,
    input  [5:0]  my_sx,                    // position inside each 48 x 48 sprite, for nx
    input  [5:0]  my_sy,
    input  [5:0]  two_sx,
    input  [5:0]  two_sy,
    output        round_end_o,              // a round-end animation is running
    output        lose_me_o,                // my marble is the one breaking
    output        lose_two_o,
    output        broken_o,                 // past the crack stage: hide the loser's marble
    output        my_crack,                 // draw a black crack on my marble here
    output        two_crack,
    output        part_on_o,                // a flying piece covers this pixel
    output [11:0] part_rgb_o
);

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

assign round_end_o = round_end;
assign lose_me_o   = lose_me;
assign lose_two_o  = lose_two;
assign broken_o    = broken;
assign my_crack    = my_crack_q;
assign two_crack   = two_crack_q;
assign part_on_o   = (part_q != 2'd0);
assign part_rgb_o  = part_rgb;

endmodule
