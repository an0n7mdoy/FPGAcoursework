`timescale 1ns / 1ps
// top.v - two-board Ethernet link test (same bitstream on both boards).
//   7-seg left 4   = good frames received (hex)
//   7-seg right 4  = bad frames received (hex)
module top (
    input  wire        CLK100MHZ,
    input [4:0] btn,
    input rst,
    input sw,
    output [3:0] pix_r,
    output [3:0] pix_g,
    output [3:0] pix_b,
    output hsync,
    output vsync,
    output wire [6:0]  SEG,
    output wire        DP,
    output wire [1:0]  spd_led,     // LD14 LD15: current speed level, 00 slow / 01 normal / 10 fast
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
    input  wire       JD_MISO,
    output reg LED16_B, LED16_G, LED16_R, LED17_B, LED17_G, LED17_R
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
    always @(posedge clk) begin
        bt1 <= btn;
        bt2 <= bt1;
        pl1 <= sw;
        player <= pl1;
    end

    always @(posedge clk) begin
        LED16_B <= player ? 1 : 0;
        LED16_G <= 0;
        LED16_R <= player ? 0 : 1;
        LED17_B <= player ? 0 : 1;
        LED17_G <= 0;
        LED17_R <= player ? 1 : 0;
    end
    
    // Send a frame every 1 ms (50,000 clocks)
    reg [15:0] timer = 0;
    always @(posedge clk)
        timer <= (timer == 49_999) ? 0 : timer + 1;

    `include "game_states.vh"

    // Buttons, sampled every 16 ms (slower than any bounce). press = down now, up at the last sample.
    //   bt2[0] = BTNC, bt2[1] = BTNU, bt2[2] = BTNL, bt2[3] = BTNR, bt2[4] = BTND
    //   BTNU = pause / CONTINUE      BTNC = START NEW GAME (menu)
    //   BTND = map config (menu)     BTNL = dash, BTNR = recalibrate (in game_top) / reset map (map config)
    //   BTNR in the pause menu = next speed (slow -> normal -> fast -> slow)
    // Each toggle bit flips once per press and is sent to the other board; game_fsm turns a flip
    // of either board's bit into one request and ignores it in states where it means nothing.
    reg       pause_s  = 1'b0;   // my BTNU toggle bit
    reg       ng_s     = 1'b0;   // my BTNC toggle bit
    reg       me_s     = 1'b0;   // my BTND toggle bit
    reg       mr_s     = 1'b0;   // my "reset map" toggle bit: BTNR in map config only (otherwise it recalibrates)
    reg       twong    = 1'b0;   // the other board's toggle bits
    reg       twome    = 1'b0;
    reg       twomr    = 1'b0;

    reg twopcbconn = 1'b0;

    // game flow, from game_fsm
    wire [2:0] state;
    wire [8:0] state_cd;          // COUNT / ROUND / VICT countdown
    wire [2:0] p0_score, p1_score;
    wire       match_over, respawn_t, tick;
    wire [2:0] blkscore = player ? p1_score : p0_score;
    wire [2:0] twoscore = player ? p0_score : p1_score;

    reg [3:0] ms   = 0;
    reg [4:0] pb_q = 0;
    wire [4:0] press = bt2 & ~pb_q;

    always @(posedge clk) if (timer == 0) begin   // once per 1 ms
        ms <= ms + 1;
        if (ms == 0) begin                         // every 16 ms
            pb_q <= bt2;
            if (press[1]) pause_s <= ~pause_s;
            if (press[0]) ng_s    <= ~ng_s;
            if (press[4]) me_s    <= ~me_s;
            if (press[3] && state == S_EDIT) mr_s <= ~mr_s;
        end
    end

    wire mchangebtn;
    reg mchange;
    wire [3:0] mrowbtn;
    wire [4:0] mcolbtn;
    reg [3:0] mrow;
    reg [4:0] mcol;
    wire pcbconn;

    // ---- Map sync: the board with the map PCB owns the map ----
    // Only it edits; it sends a third of its map in every frame (whole map every 3 ms)
    // and the other board copies each third. There is only one PCB, and JD_MISO has a
    // pull-down, so a board without it never reports one.
    wire [359:0] map_out;
    reg  [1:0]   map_tx_idx = 2'd0;   // third sent in the next frame
    always @(posedge clk)
        if (timer == 0) map_tx_idx <= (map_tx_idx == 2'd2) ? 2'd0 : map_tx_idx + 2'd1;
    wire [119:0] map_tx_chunk = map_out[map_tx_idx * 120 +: 120];

    // ---- Marble speed: 0 = slow, 1 = normal, 2 = fast. Shared by both boards ----
    // Declared here, above rmii_tx, because the payload sends them.
    reg  [1:0] speed     = 2'd1;  // the shared speed, sent to game_top
    reg        spd_t     = 1'b0;  // my "speed changed" toggle bit
    
    
    rmii_tx tx (
        .clk     (clk),
        .start   (ETH_RSTN && timer == 0),
        // Map sync: [245:126] a third of the map, [125:124] which third, [123] 1 = I own the map
        // [122] speed toggle
        // Game flow (player 0's copy is the one used): [121] respawn_t, [120] match_over,
        //   [119:114] scores {p1, p0}, [113:105] state countdown, [104:102] state
        // [101:100] speed, [99] map reset, [98] flash, [97] pcb, [96] map config, [95] new game, [94:85] spare, [84] pause,
        // [83:81] spare, [80:79] lives, [78:71] dash, [70] hit, [69:46] velx, [45:22] vely, [21:0] pos
        .payload ({122'd0, map_tx_chunk, map_tx_idx, pcbconn, spd_t, respawn_t, match_over, p1_score, p0_score, state_cd, state,
                   speed, mr_s, blkflash, pcbconn, me_s, ng_s, 10'd0, pause_s,
                   3'd0, blklives, blkdash_cd, blkhit, blkvel_x, blkvel_y, blkpos}),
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
    // In the pause menu (S_MENU), each BTNR press moves to the next level:
    // slow -> normal -> fast -> slow. Either player can press it, and the last press
    // wins: a press sets speed here and flips spd_t, and when the other board's spd_t
    // flips we take its speed. BTNR still resets the map in S_EDIT, and recalibrates
    // in play (game_top ignores it in the menu), so the three jobs never clash.
    reg        two_spd_t = 1'b0;  // the other board's toggle bit, as last seen
    wire [1:0] next_spd  = (speed == 2'd2) ? 2'd0 : speed + 2'd1;

    always @(posedge clk) begin
        if (ok && rx_payload[122] != two_spd_t) begin
            two_spd_t <= rx_payload[122];      // the other player picked a speed
            speed     <= rx_payload[101:100];
        end
        if (timer == 0 && ms == 0 && state == S_MENU && press[3]) begin   // BTNR, once per press
            speed <= next_spd;                 // I picked a speed (wins over a frame in the same clock)
            spd_t <= ~spd_t;
        end
    end
    
    wire pcb_ok = pcbconn | twopcbconn;
    
    reg [15:0] good_count = 0, bad_count = 0;
    
    // Only the map owner edits; the other board's map comes from the stream (map_wr)
    always @(posedge clk) begin
        mchange <= pcbconn && mchangebtn;
        mrow    <= mrowbtn;
        mcol    <= mcolbtn;
    end
    wire map_wr = ok && rx_payload[123] && !pcbconn;
    always @(posedge clk) begin
        if (!ETH_RSTN) begin
            good_count <= 0;
            bad_count  <= 0;
        end else begin
            if (ok) begin
                twomr      <= rx_payload[99];
                twoflash   <= rx_payload[98];
                twopcbconn <= rx_payload[97];
                twome      <= rx_payload[96];
                twong      <= rx_payload[95];
                twopause   <= rx_payload[84];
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

    // Link watchdog: frames arrive every 1 ms, so 50 ms without a good one = link lost.
    // Starts out lost, so a board on its own waits in S_LOST until it hears the other one.
    localparam [21:0] LINK_TIMEOUT = 22'd2_500_000;   // 50 ms at 50 MHz
    reg  [21:0] quiet = LINK_TIMEOUT;
    always @(posedge clk)
        if (ok)                         quiet <= 22'd0;
        else if (quiet != LINK_TIMEOUT) quiet <= quiet + 22'd1;
    wire link_lost = (quiet == LINK_TIMEOUT);

    game_fsm fsm (
        .clk          (clk),
        .rst          (rst && ETH_RSTN),
        .player       (player),
        .tick         (tick),
        .link_lost    (link_lost),
        .req_my       ({me_s,  ng_s,  pause_s}),
        .req_two      ({twome, twong, twopause}),
        .my_lives     (blklives),
        .two_lives    (twolives),
        .rx_state     (rx_payload[104:102]),
        .rx_timer     (rx_payload[113:105]),
        .rx_scores    (rx_payload[119:114]),
        .rx_match_over(rx_payload[120]),
        .rx_respawn_t (rx_payload[121]),
        .state        (state),
        .timer        (state_cd),
        .p0_score     (p0_score),
        .p1_score     (p1_score),
        .match_over   (match_over),
        .respawn_t    (respawn_t)
    );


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
        .mapreset({twomr, mr_s}),
        .pcb_ok(pcb_ok),
        .map_out(map_out),
        .map_wr(map_wr),
        .map_idx(rx_payload[125:124]),
        .map_chunk(rx_payload[245:126]),
        .state(state),
        .timer(state_cd),
        .match_over(match_over),
        .respawn_t(respawn_t),
        .tick(tick),
        .speed(speed),
        .blkflash(blkflash),
        .twoflash(twoflash)
    );
    
    seg7_hex display (
        .clk   (clk),
        .value ({good_count, bad_count}),
        .seg   (SEG),
        .an    (AN)
    );
    
    assign DP = 1;                          // decimal points off
    assign spd_led = speed;                 // shows the shared speed level on LD14, LD15
endmodule