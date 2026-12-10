`timescale 1ns / 1ps

// PIPE = 0: tile_type / in_map / raised / wall_nb 1 clock late, u / v same clock
//           (game_top's collision probes rely on this)
// PIPE = 1: one extra register stage for the 106 MHz pixel path in drawcon:
//           tile_type / in_map / raised / wall_nb 2 clocks late, u / v 1 clock late.
//           Feed it the pixel two ahead (curr_x + 2) and everything lines up as before.
module tile_map #(
    parameter PIPE = 0
)(
    input          clk,
    input   [10:0] px,        // pixel x (0..1439)
    input   [10:0] py,        // pixel y (0..899)
    input [359:0] map,
    output reg  [1:0]  tile_type, // see localparams below
    output reg         in_map,    // 1 if pixel lies inside the tile area
    output reg  [7:0]  raised,    // neighbour isn't lava: {N, S, W, E, NW, NE, SW, SE}
    output reg  [2:0]  wall_nb,   // neighbour is a spike wall: {N, W, NW}
    output      [6:0]  u,         // x inside the tile (0..79)
    output      [6:0]  v          // y inside the tile (0..79)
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

    // ================= stage 1: pixel -> tile index and neighbour indexes =================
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

    // Neighbours (for the edge shading in drawcon). A neighbour off the edge of
    // the map counts as lava, so the outside of the arena gets no shading. The
    // index wraps on the edge rows/columns, but those lookups are masked by has_*.
    wire has_n = (tile_row != 5'd0);
    wire has_s = (tile_row != ROWS - 1);
    wire has_w = (tile_col != 5'd0);
    wire has_e = (tile_col != COLS - 1);

    // stage-1 results: registered when PIPE = 1, straight through when PIPE = 0
    reg        s_valid, s_hn, s_hs, s_hw, s_he;
    reg [7:0]  s_i, s_in, s_is, s_iw, s_ie, s_inw, s_ine, s_isw, s_ise;
    reg [6:0]  s_u, s_v;

    generate if (PIPE) begin : g_pipe
        always @(posedge clk) begin
            s_valid <= valid;
            s_hn <= has_n;  s_hs <= has_s;  s_hw <= has_w;  s_he <= has_e;
            s_i   <= index;
            s_in  <= index - 8'd18;  s_is  <= index + 8'd18;
            s_iw  <= index - 8'd1;   s_ie  <= index + 8'd1;
            s_inw <= index - 8'd19;  s_ine <= index - 8'd17;
            s_isw <= index + 8'd17;  s_ise <= index + 8'd19;
            s_u <= u_full[6:0];
            s_v <= v_full[6:0];
        end
    end else begin : g_comb
        always @* begin
            s_valid = valid;
            s_hn = has_n;  s_hs = has_s;  s_hw = has_w;  s_he = has_e;
            s_i   = index;
            s_in  = index - 8'd18;  s_is  = index + 8'd18;
            s_iw  = index - 8'd1;   s_ie  = index + 8'd1;
            s_inw = index - 8'd19;  s_ine = index - 8'd17;
            s_isw = index + 8'd17;  s_ise = index + 8'd19;
            s_u = u_full[6:0];
            s_v = v_full[6:0];
        end
    end endgenerate

    assign u = s_u;
    assign v = s_v;

    // ================= stage 2: read the map, register the results =================
    wire [1:0] t_n  = map[{s_in,  1'b0} +: 2];
    wire [1:0] t_s  = map[{s_is,  1'b0} +: 2];
    wire [1:0] t_w  = map[{s_iw,  1'b0} +: 2];
    wire [1:0] t_e  = map[{s_ie,  1'b0} +: 2];
    wire [1:0] t_nw = map[{s_inw, 1'b0} +: 2];
    wire [1:0] t_ne = map[{s_ine, 1'b0} +: 2];
    wire [1:0] t_sw = map[{s_isw, 1'b0} +: 2];
    wire [1:0] t_se = map[{s_ise, 1'b0} +: 2];

    always @(posedge clk) begin
        in_map    <= s_valid;
        tile_type <= s_valid ? map[{s_i, 1'b0} +: 2] : FLOOR;   // {index,0} = index*2
        raised    <= !s_valid ? 8'd0 : {
                     s_hn         && (t_n  != LAVA),
                     s_hs         && (t_s  != LAVA),
                     s_hw         && (t_w  != LAVA),
                     s_he         && (t_e  != LAVA),
                     s_hn && s_hw && (t_nw != LAVA),
                     s_hn && s_he && (t_ne != LAVA),
                     s_hs && s_hw && (t_sw != LAVA),
                     s_hs && s_he && (t_se != LAVA) };
        wall_nb   <= !s_valid ? 3'd0 : {
                     s_hn         && (t_n  == SPIKE),
                     s_hw         && (t_w  == SPIKE),
                     s_hn && s_hw && (t_nw == SPIKE) };
    end

endmodule
