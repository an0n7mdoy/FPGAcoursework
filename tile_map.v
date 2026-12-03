`timescale 1ns / 1ps

module tile_map (
    input          clk,
    input   [10:0] px,        // current pixel x (0..1439)
    input   [10:0] py,        // current pixel y (0..899)
    //input [3:0] row,
    //input [4:0] col,
    //input changing,
    output reg  [1:0]  tile_type, // see localparams below (1 clock late)
    output reg         in_map,    // 1 if pixel lies inside the tile area (1 clock late)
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
    reg [359:0] map = {
        36'h802AAA802,   //[359:324] 9  L....LLLLLLLL....L
        36'h801050416,   //[323:288] 8  L##..#..##..#....L
        36'h900100006,   //[287:252] 7  L#........#.....#L
        36'h900740016,   //[251:216] 6  L##......#W#....#L
        36'h800000002,   //[215:180] 5  L................L
        36'h803C00002,   //[179:144] 4  L..........WW....L
        36'h801400012,   //[143:108] 3  L.#........##....L
        36'h900000006,   //[107:72 ] 2  L#..............#L
        36'h801050412,   //[71 :36 ] 1  L.#..#..##..#....L
        36'h802AAA802    //[35 :0  ] 0  L....LLLLLLLL....L
    };
//    wire [179:0] idx = row * 18 + col;
//    always @(posedge changing) begin
//        map[{idx, 1'b0} +: 2] <= map[{idx, 1'b0} +: 2] + 2'd1;
//    end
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

always @(posedge clk) begin
    in_map    <= valid;
    tile_type <= valid ? map[{index, 1'b0} +: 2] : FLOOR;   // {index,0} = index*2
end

endmodule
