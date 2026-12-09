`timescale 1ns / 1ps

module tile_map (
    input          clk,
    input   [10:0] px,        // current pixel x (0..1439)
    input   [10:0] py,        // current pixel y (0..899)
    input [359:0] map,
    output reg  [1:0]  tile_type, // see localparams below (1 clock late)
    output reg         in_map,    // 1 if pixel lies inside the tile area (1 clock late)
    output reg  [7:0]  raised,    // neighbour isn't lava: {N, S, W, E, NW, NE, SW, SE} (1 clock late)
    output reg  [2:0]  wall_nb,   // neighbour is a spike wall: {N, W, NW} (1 clock late)
    output  [6:0]  u,         // x inside the tile (0..79), same clock
    output  [6:0]  v          // y inside the tile (0..79), same clock
);

    // Tile encodings
    localparam [1:0] FLOOR  = 2'd0,
                     SPIKE  = 2'd1,
                     LAVA   = 2'd2,
                     PUDDLE = 2'd3;

    localparam COLS     = 18;
    localparam ROWS     = 10;
    localparam TILE     = 80;     // the divide below assumes 80 (= 16 * 5)
    localparam Y_OFFSET = 100;

    // ---------- Map definition ----------
//    reg [359:0] map = {
//        36'h802AAA802,   //[359:324] 9  L....LLLLLLLL....L
//        36'h801050416,   //[323:288] 8  L##..#..##..#....L
//        36'h900100006,   //[287:252] 7  L#........#.....#L
//        36'h900740016,   //[251:216] 6  L##......#W#....#L
//        36'h800000002,   //[215:180] 5  L................L
//        36'h803C00002,   //[179:144] 4  L..........WW....L
//        36'h801400012,   //[143:108] 3  L.#........##....L
//        36'h900000006,   //[107:72 ] 2  L#..............#L
//        36'h801050412,   //[71 :36 ] 1  L.#..#..##..#....L
//        36'h802AAA802    //[35 :0  ] 0  L....LLLLLLLL....L
//    };

    // ---------- Pixel -> tile lookup ----------
    // x / 80 == (x / 16) / 5: a free shift, then a small 7-bit divide by 5.
    wire [10:0] y_rel    = py - Y_OFFSET;
    wire [4:0]  tile_col = px[10:4]    / 7'd5;
    wire [4:0]  tile_row = y_rel[10:4] / 7'd5;
    wire        valid    = (py >= Y_OFFSET) && (py < Y_OFFSET + ROWS*TILE)
                           && (px < COLS*TILE);

    wire [7:0]  index    = tile_row * COLS + tile_col;

    // Position inside the tile: remainder = x - col*80, with *80 = (n<<6) + (n<<4)
    wire [10:0] col80    = ({6'd0, tile_col} << 6) + ({6'd0, tile_col} << 4);
    wire [10:0] row80    = ({6'd0, tile_row} << 6) + ({6'd0, tile_row} << 4);
    wire [10:0] u_full   = px    - col80;
    wire [10:0] v_full   = y_rel - row80;
    assign u = u_full[6:0];
    assign v = v_full[6:0];

    // ---------- Neighbour lookups (for the edge shading in drawcon) ----------
    // A neighbour off the edge of the map counts as lava, so the outside of
    // the arena gets no shading. The index wraps on the edge rows/columns, but
    // those lookups are masked by the has_* flags.
    wire has_n = (tile_row != 5'd0);
    wire has_s = (tile_row != ROWS - 1);
    wire has_w = (tile_col != 5'd0);
    wire has_e = (tile_col != COLS - 1);

    wire [1:0] t_n  = map[{index - 8'd18, 1'b0} +: 2];
    wire [1:0] t_s  = map[{index + 8'd18, 1'b0} +: 2];
    wire [1:0] t_w  = map[{index - 8'd1,  1'b0} +: 2];
    wire [1:0] t_e  = map[{index + 8'd1,  1'b0} +: 2];
    wire [1:0] t_nw = map[{index - 8'd19, 1'b0} +: 2];
    wire [1:0] t_ne = map[{index - 8'd17, 1'b0} +: 2];
    wire [1:0] t_sw = map[{index + 8'd17, 1'b0} +: 2];
    wire [1:0] t_se = map[{index + 8'd19, 1'b0} +: 2];

always @(posedge clk) begin
    in_map    <= valid;
    tile_type <= valid ? map[{index, 1'b0} +: 2] : FLOOR;   // {index,0} = index*2
    raised    <= !valid ? 8'd0 : {
                 has_n          && (t_n  != LAVA),
                 has_s          && (t_s  != LAVA),
                 has_w          && (t_w  != LAVA),
                 has_e          && (t_e  != LAVA),
                 has_n && has_w && (t_nw != LAVA),
                 has_n && has_e && (t_ne != LAVA),
                 has_s && has_w && (t_sw != LAVA),
                 has_s && has_e && (t_se != LAVA) };
    wall_nb   <= !valid ? 3'd0 : {
                 has_n          && (t_n  == SPIKE),
                 has_w          && (t_w  == SPIKE),
                 has_n && has_w && (t_nw == SPIKE) };
end

endmodule
