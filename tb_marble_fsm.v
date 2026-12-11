`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// tb_marble_fsm - self-checking testbench for the marble FSM in game_top
//   (READY -> DASHING -> COOLDOWN -> READY, DEAD, respawn).
//   Part 1, directed: dash timing, no dash without tilt or during cooldown,
//   pause mid-dash, death in lava, death by the third hit, respawn.
//   Part 2, random: 20,000 ticks of random tilt, BTNL, collisions and pauses,
//   checking on every tick that the FSM state agrees with dash_cd and lives,
//   that a dead marble never moves, and that a pause changes nothing.
//   Prints PASS / FAIL for each check and a total at the end.
//
//   The accelerometer is replaced by forcing acl_x / acl_y. Outside Vivado:
//     iverilog -o tb_marble -s tb_marble_fsm tb_marble_fsm.v sim_rom_stubs.v game_top.v \
//       adxl362_ctrl.v tile_map.v drawcon.v arena_draw.v dash_trail.v round_end_fx.v \
//       end_screen.v edit_overlay.v info_bar.v pause_menu.v eth_warning.v vga.v && vvp tb_marble
//////////////////////////////////////////////////////////////////////////////////
module tb_marble_fsm;
    `include "game_states.vh"

    reg clk = 1'b0;
    always #10 clk = ~clk;                       // 50 MHz

    reg               rst = 1'b0, respawn_t = 1'b0;
    reg        [2:0]  state = S_PLAY;
    reg        [4:0]  btn = 5'd0;                // btn[2] = BTNL = dash
    reg        [10:0] tpx = 11'd1000, tpy = 11'd200;   // the other marble, far away by default
    reg signed [23:0] tvx = 24'sd0, tvy = 24'sd0;
    reg        [7:0]  tdcd = 8'd0;               // the other marble's dash_cd (> 140 = dashing)
    reg signed [7:0]  ax = 8'sd0, ay = 8'sd0;    // forced accelerometer reading

    wire [10:0] px, py;
    wire [1:0]  blklives;
    wire [7:0]  blkdash_cd;
    wire        tick;

    // TICK_DIV 400: short ticks, but long enough for the dash vector (dvx/dvy) to build up
    game_top #(.TICK_DIV(400)) g (
        .pixclk(1'b0), .clk(clk), .rst(rst), .player(1'b0), .btn(btn), .twohit(1'b0),
        .twolives(2'd3), .twoscore(3'd0), .twodash_cd(tdcd), .twopos_x(tpx), .twopos_y(tpy),
        .twovel_x(tvx), .twovel_y(tvy), .blkpos_x(px), .blkpos_y(py), .fvel_x(), .fvel_y(),
        .blkhit(), .blklives(blklives), .blkscore(3'd0), .blkdash_cd(blkdash_cd),
        .pix_r(), .pix_g(), .pix_b(), .hsync(), .vsync(),
        .ACL_MISO(1'b0), .ACL_MOSI(), .ACL_SCLK(), .ACL_CSN(),
        .mrow(4'd0), .mcol(5'd0), .mchange(1'b0), .mapreset(2'b00), .pcb_ok(1'b0),
        .map_out(), .map_wr(1'b0), .map_idx(2'd0), .map_chunk(120'd0),
        .state(state), .timer(9'd0), .match_over(1'b0), .respawn_t(respawn_t), .tick(tick),
        .speed(2'd1), .blkflash(), .twoflash(1'b0));

    initial begin
        force g.acl_x = ax;
        force g.acl_y = ay;
    end

    localparam [1:0] READY = 2'd0, DASHING = 2'd1, COOLDOWN = 2'd2, DEAD = 2'd3;   // = game_top M_*
    // tilt directions (INVERT_X = 1, SWAP_XY = 1): tilt_x = -acl_y
    localparam signed [7:0] RIGHT = -8'sd20, LEFT = 8'sd40;

    // ---------------- helpers ----------------
    integer checks = 0, errors = 0, n, t;
    integer seed = 7;
    reg [1:0]  ms_was;
    reg [7:0]  cd_was;
    reg [10:0] x_was, y_was;

    task check;
        input            ok;
        input [8*64-1:0] what;
        begin
            checks = checks + 1;
            if (ok) $display("PASS  %0s", what);
            else begin
                errors = errors + 1;
                $display("FAIL  %0s   (mstate=%0d dash_cd=%0d lives=%0d inv_cd=%0d pos=%0d,%0d)",
                         what, g.mstate, g.dash_cd, g.lives, g.inv_cd, px, py);
            end
        end
    endtask

    task ticks;                                  // wait n ticks; inputs change just after the move step
        input integer k;
        begin
            repeat (k) begin
                @(posedge tick);
                repeat (10) @(posedge clk);
                #1;
            end
        end
    endtask

    task respawn;                                // what game_fsm does for a new round
        begin
            respawn_t = ~respawn_t;
            ticks(1);
        end
    endtask

    task dash_now;                               // tilt right and press BTNL for one tick
        begin
            ay = RIGHT;
            btn[2] = 1'b1; ticks(1);
            btn[2] = 1'b0;
        end
    endtask

    // ---------------- part 1: directed ----------------
    initial begin
        repeat (20) @(posedge clk);
        rst = 1'b1;
        respawn;
        check(g.mstate == READY && g.lives == 3 && g.dash_cd == 0, "respawn: READY, 3 lives");

        btn[2] = 1'b1; ticks(1); btn[2] = 1'b0; ticks(1);
        check(g.mstate == READY, "BTNL with no tilt: no dash");

        dash_now;
        check(g.mstate == DASHING && g.dash_cd == 180, "BTNL while tilting: READY -> DASHING, dash_cd 180");
        ay = 8'sd0;

        ticks(20);
        state = S_MENU;
        ms_was = g.mstate; cd_was = g.dash_cd; x_was = px; y_was = py;
        ticks(10);
        check(g.mstate == ms_was && g.dash_cd == cd_was && px == x_was && py == y_was,
              "pause mid-dash: state, timer and position frozen");
        state = S_PLAY;

        n = 20;                                  // 20 dash ticks used before the pause
        while (g.mstate == DASHING && n < 100) begin ticks(1); n = n + 1; end
        check(n == 40 && g.mstate == COOLDOWN && g.dash_cd == 140, "DASHING lasts 40 ticks -> COOLDOWN");

        dash_now;
        check(g.mstate == COOLDOWN, "BTNL during COOLDOWN: ignored");
        ay = 8'sd0;

        n = 1;                                   // the tick used by dash_now
        while (g.mstate == COOLDOWN && n < 300) begin ticks(1); n = n + 1; end
        check(n == 140 && g.mstate == READY && g.dash_cd == 0, "COOLDOWN lasts 140 ticks -> READY");

        // ---- death in lava: roll left into column 0 ----
        // the default map has walls at column 0 of rows 4 and 5 (y = 500 is their border): make them lava
        g.map[145:144] = 2'b10;
        g.map[181:180] = 2'b10;
        ay = LEFT;
        n = 0;
        while (g.mstate != DEAD && n < 2000) begin ticks(1); n = n + 1; end
        check(g.mstate == DEAD && g.lives == 0 && g.in_lava, "roll into lava: DEAD, 0 lives");
        x_was = px; y_was = py;
        btn[2] = 1'b1; ticks(5); btn[2] = 1'b0;
        check(g.mstate == DEAD && px == x_was && py == y_was, "DEAD: marble stops, BTNL ignored");
        ay = 8'sd0;
        g.map = g.map_def;
        respawn;
        check(g.mstate == READY && g.lives == 3 && px == 11'd200, "respawn after DEAD: READY at the start");

        // ---- pushing into a marble pinned on a wall: it reports moving away but never moves ----
        tpx = px + 11'd50; tpy = py; tvx = 24'sd600;
        ay = RIGHT; ticks(120);
        check(px <= 11'd200, "pushing a pinned marble: no overlap");
        tpx = px + 11'd2; tpy = py - 11'd50; tvx = 24'sd0;   // touching from above: can still roll past
        x_was = px; ticks(30);
        check(px > x_was, "touching from above: still rolls sideways");
        ay = 8'sd0; tpx = 11'd1000; tpy = 11'd200;
        respawn;

        // ---- death by hits: the other marble sits on mine, dashing ----
        tdcd = 8'd160;
        tpx = px; tpy = py; ticks(1);
        check(g.lives == 2 && g.inv_cd == 60 && g.mstate == READY, "first hit: 2 lives, invulnerable");
        tpx = px; tpy = py; ticks(30);
        check(g.lives == 2, "invulnerable: no life lost for 1 s");
        n = 0;
        while (g.mstate != DEAD && n < 200) begin tpx = px; tpy = py; ticks(1); n = n + 1; end
        check(g.mstate == DEAD && g.lives == 0 && !g.in_lava, "third hit: DEAD");
        tdcd = 8'd0; tpx = 11'd1000; tpy = 11'd200;
        respawn;

        // ---------------- part 2: random ----------------
        // On every tick: DASHING <-> dash_cd > 140, READY <-> dash_cd == 0,
        // DEAD <-> lives == 0, dead = not moving, paused = nothing changes.
        for (t = 0; t < 20000 && errors < 20; t = t + 1) begin
            if ($random(seed) % 25 == 0) begin ax = $random(seed) % 45; ay = $random(seed) % 45; end
            btn[2] = ($random(seed) % 4 == 0);
            if ($random(seed) % 3 == 0) begin tpx = px + $random(seed) % 40; tpy = py + $random(seed) % 40; end
            else begin tpx = 11'd1000; tpy = 11'd200; end
            tdcd  = ($random(seed) % 4 == 0) ? 8'd160 : 8'd0;
            tvx   = $random(seed) % 2000;
            tvy   = $random(seed) % 2000;
            state = ($random(seed) % 50 == 0) ? S_MENU : S_PLAY;

            ms_was = g.mstate; cd_was = g.dash_cd; x_was = px; y_was = py;
            ticks(1);

            if (state != S_PLAY && !(g.mstate == ms_was && g.dash_cd == cd_was && px == x_was && py == y_was))
                check(0, "random: pause changed the marble");
            if ((g.mstate == DASHING) != (g.dash_cd > 140) && g.mstate != DEAD)
                check(0, "random: DASHING disagrees with dash_cd");
            if ((g.mstate == READY) != (g.dash_cd == 0) && g.mstate != DEAD)
                check(0, "random: READY disagrees with dash_cd");
            if ((g.mstate == DEAD) != (g.lives == 0))
                check(0, "random: DEAD disagrees with lives");
            if (ms_was == DEAD && (px != x_was || py != y_was))
                check(0, "random: dead marble moved");
            if (ms_was == DEAD && $random(seed) % 3 == 0)
                respawn;
        end
        check(errors == 0, "random: 20000 ticks, every rule held");

        $display("---- %0d checks, %0d failed ----", checks, errors);
        $finish;
    end
endmodule
