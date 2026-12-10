`timescale 1ns / 1ps
// top.v - two-board Ethernet link test (same bitstream on both boards).
//   7-seg left 4   = good frames received (hex)
//   7-seg right 4  = bad frames received (hex)
module top (
    input  wire        CLK100MHZ,
    input [4:0] btn,
    input rst,
    input sw,
    input [1:0] spd_sw,             // SW1, SW2: how many are up = speed (picked in the pause menu)
    output [3:0] pix_r,
    output [3:0] pix_g,
    output [3:0] pix_b,
    output hsync,
    output vsync,
    output wire [6:0]  SEG,
    output wire        DP,
    output wire [1:0]  spd_led,     // LD1 LD0: current speed level, 00 slow / 01 normal / 10 fast
    output wire [7:0]  AN,
    output wire        ETH_REFCLK,
    output reg         ETH_RSTN = 0,
    output wire        ETH_TXEN,
    output wire [1:0]  ETH_TXD,
    input  wire        ETH_CRSDV,
    input  wire [1:0]  ETH_RXD,
    input  ACL_MISO,
    output ACL_MOSI,
    output ACL_SCLK,
    output ACL_CSN,
    output wire       JD_SCK, JD_SER, JD_RCLK, JD_LOAD,
    input  wire       JD_MISO
);
    // Clocking Wizard IP: clk_out1 = 50 MHz, clk_out2 = 50 MHz at 45 deg (to the PHY)
    wire clk, locked, pixclk;
    clk_wiz_0 clocks (
        .clk_in1  (CLK100MHZ),
        .clk_out1 (clk),
        .clk_out2 (ETH_REFCLK),
        .clk_out3 (pixclk),
        .locked   (locked)                  // high once the clocks are stable
    );


    reg [21:0] twopos;
    wire [21:0] blkpos;
    reg signed [23:0] twovel_x, twovel_y;
    wire signed [23:0] blkvel_x, blkvel_y;
    reg twohit;
    wire blkhit;
    reg [7:0] twodash_cd;
    wire [7:0] blkdash_cd;
    reg [1:0] twolives = 2'd3;    
    wire [1:0] blklives;
    reg [2:0] twoscore;
    wire [2:0] blkscore;
    wire blkflash;
    reg  twoflash = 1'b0;
    // Hold the PHY in reset until the clocks are stable, then 1 ms more.
    // ETH_RSTN also acts as the reset for this whole design: TX/RX flush any
    // junk state from before 'locked' within ~1000 clocks, well inside that 1 ms.
    reg [15:0] rst_count = 0;
    reg twopause = 1'b0;
    always @(posedge clk)
        if (!locked) begin
            rst_count <= 0;
            ETH_RSTN  <= 0;
        end else if (rst_count != 50_000)
            rst_count <= rst_count + 1;
        else
            ETH_RSTN  <= 1;

    // Synchronise the switches to clk
    reg [4:0] bt1 = 0, bt2 = 0;
    reg pl1, player;
    reg [1:0] ss1 = 0, ss2 = 0;
    always @(posedge clk) begin
        bt1 <= btn;
        bt2 <= bt1;
        pl1 <= sw;
        player <= pl1;
        ss1 <= spd_sw;
        ss2 <= ss1;
    end
    

    // Send a frame every 1 ms (50,000 clocks)
    reg [15:0] timer = 0;
    always @(posedge clk)
        timer <= (timer == 49_999) ? 0 : timer + 1;

    // Buttons, sampled every 16 ms (slower than any bounce). press = down now, up at the last sample.
    //   bt2[0] = BTNC, bt2[1] = BTNU, bt2[2] = BTNL, bt2[3] = BTNR, bt2[4] = BTND
    //   BTNU = pause / CONTINUE      BTNC = START NEW GAME (menu)
    //   BTND = map config (menu)     BTNL = dash, BTNR = recalibrate (in game_top)
    reg       pause_s  = 1'b0;   // my pause toggle bit
    reg       ng_s     = 1'b0;   // my "start new game" toggle bit: flips on every press
    reg       twong    = 1'b0;   // the other board's "start new game" bit
    wire      paused   = ~(pause_s ^ twopause);
    
    reg       me_s     = 1'b0;   // my "map config" toggle bit: flips on every BTND press in the menu
    reg       twome    = 1'b0;   // the other board's "map config" bit
    wire      map_edit = paused && (me_s ^ twome);   // shared: map config is on for both boards or neither

    reg twopcbconn = 1'b0;

    wire game_over, vic_done;   // from game_top
    reg  vd_q = 1'b0;           // vic_done at the last 16 ms sample
    
    reg [3:0] ms   = 0;
    reg [4:0] pb_q = 0;
    wire [4:0] press = bt2 & ~pb_q;

    always @(posedge clk) if (timer == 0) begin   // once per 1 ms
        ms <= ms + 1;
        if (ms == 0) begin                         // every 16 ms
            pb_q <= bt2;
            vd_q <= vic_done;
            if (map_edit) begin
                // leave map configuring: BTND again, or the other player pressed CONTINUE
                if (press[4]) me_s <= ~me_s;
            end else begin
                if (press[1] || (paused && press[0]))
                    pause_s <= ~pause_s;                     // BTNU pause / CONTINUE; new game also starts play
                if (paused && press[0]) ng_s     <= ~ng_s;   // START NEW GAME
                if (paused && press[1] && game_over) ng_s <= ~ng_s;   // CONTINUE after a win = new game too
                if (paused && press[4]) me_s <= ~me_s;    // EDIT MAP
                if (vic_done && !vd_q && !paused && !player) pause_s <= ~pause_s;
            end
        end
    end

    wire mchangebtn;
    reg mchange;
    wire [3:0] mrowbtn;
    wire [4:0] mcolbtn;
    reg [3:0] mrow;
    reg [4:0] mcol;
    wire pcbconn;

    // ---- Marble speed: 0 = slow, 1 = normal, 2 = fast. Shared by both boards ----
    // Declared here, above rmii_tx, because the payload sends them.
    reg  [1:0] speed     = 2'd1;  // the shared speed, sent to game_top
    reg        spd_t     = 1'b0;  // my "speed changed" toggle bit
    
    
    rmii_tx tx (
        .clk     (clk),
        .start   (ETH_RSTN && timer == 0),
        // [101] flash, [100] speed toggle, [99:98] speed, [97] pcb, [96] map config, [95] new game, [94:85] map key,
        // [84] pause, [83:81] score, [80:79] lives, [78:71] dash, [70] hit, [69:46] velx, [45:22] vely, [21:0] pos
        .payload ({266'd0, blkflash, spd_t, speed, pcbconn, me_s, ng_s, (pcbconn ? {mchange, mrow, mcol} : 10'b0), pause_s, blkscore, blklives, blkdash_cd, blkhit, blkvel_x, blkvel_y, blkpos}),
        .tx_en   (ETH_TXEN),
        .txd     (ETH_TXD),
        .busy    ()
    );

    // Receive, show the other board's switches, count good and bad frames
    wire         ok, bad;
    wire [367:0] rx_payload;
    rmii_rx rx (
        .clk     (clk),
        .crs_dv  (ETH_CRSDV),
        .rxd     (ETH_RXD),
        .ok      (ok),
        .bad     (bad),
        .payload (rx_payload)
    );
    
    map_scanner keys (
        .clk (clk),            // the 50 MHz clk_wiz output, same as before
        .sck (JD_SCK),
        .ser (JD_SER),
        .rclk(JD_RCLK),
        .load(JD_LOAD),
        .miso(JD_MISO),
        .any (mchangebtn),
        .row (mrowbtn),        // already [3:0]
        .col (mcolbtn),        // already [4:0]
        .keys(),     
        .present(pcbconn)           // 180-bit debug output, leave unconnected
    );

    // ---- Marble speed: picking it and sharing it ----
    // The number of switches up (SW1, SW2) is the level: none = slow, one (either) = normal,
    // both = fast. A switch change only counts while the pause menu is open (not in map
    // config), and whoever changed it last wins: a change sets speed here and flips spd_t,
    // and when the other board's spd_t flips we take its speed.
    wire [1:0] sw_lvl = {1'b0, ss2[0]} + {1'b0, ss2[1]};
    reg  [1:0] sw_lvl_q  = 2'd0;  // switch level at the last 16 ms sample
    reg        sw_seen   = 1'b0;  // 0 until the first sample, so power-up isn't a change
    reg        two_spd_t = 1'b0;  // the other board's toggle bit, as last seen

    always @(posedge clk) begin
        if (ok && rx_payload[100] != two_spd_t) begin
            two_spd_t <= rx_payload[100];      // the other player picked a speed
            speed     <= rx_payload[99:98];
        end
        if (timer == 0 && ms == 0) begin       // every 16 ms, like the buttons
            sw_lvl_q <= sw_lvl;
            sw_seen  <= 1'b1;
            if (sw_seen && paused && !map_edit && sw_lvl != sw_lvl_q) begin
                speed <= sw_lvl;               // I picked a speed (wins over a frame in the same clock)
                spd_t <= ~spd_t;
            end
        end
    end
    
    wire pcb_ok = pcbconn | twopcbconn;
    
    reg [15:0] good_count = 0, bad_count = 0;
    
    always @(posedge clk) begin
        if (pcbconn) begin
            mchange <= mchangebtn;
            mrow <= mrowbtn;
            mcol <= mcolbtn;
        end else if (ok) begin
            mchange <= rx_payload[94];
            mrow    <= rx_payload[93:90];
            mcol    <= rx_payload[89:85];
        end
    end
    always @(posedge clk) begin
        if (!ETH_RSTN) begin
            good_count <= 0;
            bad_count  <= 0;
        end else begin
            if (ok) begin
                twoflash   <= rx_payload[101];
                twopcbconn <= rx_payload[97];
                twome      <= rx_payload[96];
                twong      <= rx_payload[95];
                twopause   <= rx_payload[84];
                twoscore   <= rx_payload[83:81];
                twolives   <= rx_payload[80:79];
                twodash_cd <= rx_payload[78:71];
                twohit     <= rx_payload[70];
                twovel_x   <= rx_payload[69:46];
                twovel_y   <= rx_payload[45:22];
                twopos     <= rx_payload[21:0];
                good_count <= good_count + 1;
            end
            if (bad)
                bad_count <= bad_count + 1;
        end
    end
    
    
    game_top #(.TICK_DIV(833333)) game (      // 50 MHz / 60 Hz
        .pixclk(pixclk),
        .clk(clk),
        .rst(rst && ETH_RSTN),
        .player(player),
        .btn(bt2),
        .blkhit(blkhit),
        .twodash_cd(twodash_cd),
        .blkdash_cd(blkdash_cd),
        .blklives(blklives),
        .blkscore(blkscore),
        .twopos_x(twopos[21:11]),
        .twopos_y(twopos[10:0]),
        .twovel_x(twovel_x),
        .twovel_y(twovel_y),
        .pix_r(pix_r),
        .pix_g(pix_g),
        .pix_b(pix_b),
        .blkpos_x(blkpos[21:11]),
        .blkpos_y(blkpos[10:0]),
        .fvel_x(blkvel_x),
        .fvel_y(blkvel_y),
        .twohit(twohit),
        .twolives(twolives),
        .twoscore(twoscore),
        .hsync(hsync), .vsync(vsync),
        .ACL_MISO(ACL_MISO),
        .ACL_MOSI(ACL_MOSI),
        .ACL_SCLK(ACL_SCLK),
        .ACL_CSN(ACL_CSN),
        .mrow(mrow),
        .mcol(mcol),
        .mchange(mchange),
        .pause(paused),
        .newgame(ng_s ^ twong ^ map_edit),
        .map_edit(map_edit),
        .pcb_ok(pcb_ok),
        .speed(speed),
        .blkflash(blkflash),
        .twoflash(twoflash),
        .game_over(game_over),
        .vic_done(vic_done)
    );
    
    seg7_hex display (
        .clk   (clk),
        .value ({good_count, bad_count}),
        .seg   (SEG),
        .an    (AN)
    );
    
    assign DP = 1;                          // decimal points off
    assign spd_led = speed;                 // shows the shared speed level on LD1, LD0
endmodule
