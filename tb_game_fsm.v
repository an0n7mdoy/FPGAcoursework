`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// tb_game_fsm - self-checking testbench for game_fsm.
//   p0 = player 0 (decides), p1 = player 1, fed p0's outputs as if over the link.
//   Plays a whole match and the edge cases: pause during the countdown,
//   simultaneous presses, presses that mean nothing in a state, a draw,
//   victory, link loss with and without a press in flight, map edit.
//   Prints PASS / FAIL for each check and a total at the end.
//////////////////////////////////////////////////////////////////////////////////
module tb_game_fsm;
    `include "game_states.vh"

    reg clk = 1'b0;
    always #10 clk = ~clk;                       // 50 MHz

    reg        rst = 1'b0, tick = 1'b0;
    reg        lost0 = 1'b1, lost1 = 1'b1;       // each board's link watchdog
    reg  [2:0] req_my = 3'd0, req_two = 3'd0;    // toggle bits {edit, new game, pause}
    reg  [1:0] lives0 = 2'd3, lives1 = 2'd3;

    wire [2:0] state, p0s, p1s, state1, p0s1, p1s1;
    wire [8:0] timer, timer1;
    wire       mo, rt, mo1, rt1;

    game_fsm p0 (
        .clk(clk), .rst(rst), .player(1'b0), .tick(tick), .link_lost(lost0),
        .req_my(req_my), .req_two(req_two), .my_lives(lives0), .two_lives(lives1),
        .rx_state(3'd0), .rx_timer(9'd0), .rx_scores(6'd0), .rx_match_over(1'b0), .rx_respawn_t(1'b0),
        .state(state), .timer(timer), .p0_score(p0s), .p1_score(p1s), .match_over(mo), .respawn_t(rt));

    game_fsm p1 (
        .clk(clk), .rst(rst), .player(1'b1), .tick(tick), .link_lost(lost1),
        .req_my(3'd0), .req_two(3'd0), .my_lives(2'd3), .two_lives(2'd3),
        .rx_state(state), .rx_timer(timer), .rx_scores({p1s, p0s}), .rx_match_over(mo), .rx_respawn_t(rt),
        .state(state1), .timer(timer1), .p0_score(p0s1), .p1_score(p1s1), .match_over(mo1), .respawn_t(rt1));

    // ---------------- helpers ----------------
    integer checks = 0, errors = 0, i;
    reg     rt_was;

    task check;
        input            ok;
        input [8*64-1:0] what;
        begin
            checks = checks + 1;
            if (ok) $display("PASS  %0s", what);
            else begin
                errors = errors + 1;
                $display("FAIL  %0s   (state=%0d timer=%0d scores=%0d:%0d match_over=%0d p1 state=%0d)",
                         what, state, timer, p0s, p1s, mo, state1);
            end
        end
    endtask

    task step;                                   // n clocks, inputs change 1 ns after the edge
        input integer n;
        begin
            repeat (n) @(posedge clk);
            #1;
        end
    endtask

    task ticks;                                  // n 60 Hz ticks, one clock wide each
        input integer n;
        begin
            repeat (n) begin
                tick = 1'b1; step(1);
                tick = 1'b0; step(1);
            end
        end
    endtask

    task press_my;  input integer b; begin req_my[b]  = ~req_my[b];  step(2); end endtask
    task press_two; input integer b; begin req_two[b] = ~req_two[b]; step(2); end endtask

    localparam PAUSE = 0, NEW = 1, EDIT = 2;

    // ---------------- test sequence ----------------
    initial begin
        step(3); rst = 1'b1; step(5);
        check(state == S_LOST && state1 == S_LOST, "power-up, no link: both boards wait in LOST");

        lost0 = 1'b0; lost1 = 1'b0; step(3);
        check(state == S_MENU,  "link up: LOST -> MENU");
        check(state1 == S_MENU, "player 1 copies MENU");

        rt_was = rt;
        press_two(PAUSE);
        check(state == S_COUNT && timer == 9'd120, "BTNU on player 1: MENU -> COUNT, timer 120");
        check(rt == rt_was, "resuming does not respawn");

        ticks(10);
        check(timer == 9'd110, "COUNT counts down on ticks");
        press_my(PAUSE);
        check(state == S_MENU, "BTNU: COUNT -> MENU");
        ticks(20);
        check(timer == 9'd110, "timer frozen behind the menu");
        press_my(PAUSE);
        check(state == S_COUNT && timer == 9'd120, "CONTINUE restarts the 2 s countdown");

        ticks(120); step(2);
        check(state == S_PLAY,  "COUNT -> PLAY after 120 ticks");
        check(state1 == S_PLAY, "player 1 follows into PLAY");

        req_my[PAUSE] = ~req_my[PAUSE]; req_two[PAUSE] = ~req_two[PAUSE]; step(2);
        check(state == S_MENU, "both boards press BTNU together: one pause, not cancelled");
        press_my(PAUSE); ticks(120); step(2);
        check(state == S_PLAY, "resumed to PLAY");

        press_two(NEW);
        press_my(EDIT);
        check(state == S_PLAY, "BTNC and BTND ignored during PLAY");

        lives1 = 2'd0; step(2);
        check(state == S_ROUND && p0s == 3'd1 && p1s == 3'd0, "player 1 out: PLAY -> ROUND, player 0 scores");
        press_my(PAUSE);
        check(state == S_ROUND, "BTNU ignored during ROUND");
        rt_was = rt;
        ticks(120); step(2);
        check(state == S_COUNT && rt != rt_was, "ROUND -> COUNT, respawn_t flips");
        check(rt1 == rt && p0s1 == 3'd1, "player 1 copies respawn_t and the score");
        lives1 = 2'd3;

        ticks(120); step(2);
        lives0 = 2'd0; lives1 = 2'd0; step(2);
        check(state == S_ROUND && p0s == 3'd1 && p1s == 3'd0, "both out at once: draw, no points");
        ticks(120); step(2);
        lives0 = 2'd3; lives1 = 2'd3;

        for (i = 1; i <= 5; i = i + 1) begin     // player 1 wins the next five rounds
            ticks(120); step(2);
            lives0 = 2'd0; step(2);
            ticks(120); step(2);
            lives0 = 2'd3;
        end
        check(state == S_VICT && mo && timer == 9'd300 && p1s == 3'd5, "fifth point: ROUND -> VICT, match over");
        check(state1 == S_VICT && p1s1 == 3'd5, "player 1 shows the victory too");
        press_my(PAUSE);
        check(state == S_VICT, "BTNU ignored during VICT");
        ticks(300); step(2);
        check(state == S_MENU && mo, "VICT -> MENU after 5 s, scores kept for the screen");

        press_two(PAUSE);
        check(state == S_COUNT && p0s == 3'd0 && p1s == 3'd0 && !mo, "CONTINUE after a win starts a new match");

        ticks(120); step(2);
        lost0 = 1'b1; lost1 = 1'b1; step(2);
        check(state == S_LOST && state1 == S_LOST, "link lost in PLAY: both boards LOST");
        press_two(PAUSE);                        // a press made while the link is down
        lost0 = 1'b0; lost1 = 1'b0; step(3);
        check(state == S_MENU, "link back: LOST -> MENU, the press made while lost is dropped");

        lost0 = 1'b1; step(2);
        req_two[EDIT] = ~req_two[EDIT]; lost0 = 1'b0; step(3);   // toggle arrives with the first frame back
        check(state == S_MENU, "link back with a changed toggle bit: no phantom press");

        press_my(PAUSE); ticks(120); step(2);
        lives1 = 2'd0; step(2);
        check(state == S_ROUND && p0s == 3'd1, "round lost again: player 0 scores");
        lost0 = 1'b1; step(2); lost0 = 1'b0; step(3);
        check(state == S_MENU, "link dropped during ROUND: back in MENU");
        rt_was = rt;
        press_my(PAUSE);
        check(state == S_COUNT && rt != rt_was && p0s == 3'd1, "resume after a dropped round respawns, no extra point");
        lives1 = 2'd3;

        press_my(PAUSE);
        press_my(EDIT);
        check(state == S_EDIT, "BTND in MENU: MENU -> EDIT");
        press_two(PAUSE); press_my(NEW);
        check(state == S_EDIT, "BTNU and BTNC ignored in EDIT");
        press_two(EDIT);
        check(state == S_COUNT && p0s == 3'd0 && p1s == 3'd0, "BTND again: EDIT -> COUNT, new match");

        lost1 = 1'b1; step(2);
        check(state1 == S_LOST && state == S_COUNT, "player 1 alone loses the link: only player 1 shows LOST");

        $display("---- %0d checks, %0d failed ----", checks, errors);
        $finish;
    end
endmodule
