`timescale 1ns / 1ps

module tile_map (
    input  wire        clk,
    input  wire [10:0] px,        // current pixel x (0..1439)
    input  wire [10:0] py,        // current pixel y (0..899)
    output reg  [1:0]  tile_type, // see localparams below (1 clock late)
    output reg         in_map,    // 1 if pixel lies inside the tile area (1 clock late)
    output wire [6:0]  u,         // x inside the tile (0..79), same clock
    output wire [6:0]  v          // y inside the tile (0..79), same clock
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
    // '#' = spike wall, '.' = floor, 'L' = lava, 'W' = puddle
    function [COLS*8-1:0] get_row(input integer r);
        case (r)
            0: get_row = "L....LLLLLLLL....L";
            1: get_row = "L.#..#..##..#....L";
            2: get_row = "L#..............#L";
            3: get_row = "L.#........##....L";
            4: get_row = "L..........WW....L";
            5: get_row = "L................L";
            6: get_row = "L##......#W#....#L";
            7: get_row = "L#........#.....#L";
            8: get_row = "L##..#..##..#....L";
            9: get_row = "L....LLLLLLLL....L";
            default: get_row = "..................";
        endcase
    endfunction

    function [1:0] decode(input [7:0] c);
        case (c)
            "#":     decode = SPIKE;
            "L":     decode = LAVA;
            "W":     decode = PUDDLE;
            default: decode = FLOOR;
        endcase
    endfunction

    // ---------- Build the ROM ----------
    reg [1:0] tiles [0:ROWS*COLS-1];
    integer r, c;
    reg [COLS*8-1:0] row;

    initial begin
        for (r = 0; r < ROWS; r = r + 1) begin
            row = get_row(r);
            for (c = 0; c < COLS; c = c + 1)
                tiles[r*COLS + c] = decode(row[(COLS-1-c)*8 +: 8]);
        end
    end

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
        tile_type <= valid ? tiles[index] : FLOOR;
    end

endmodule
