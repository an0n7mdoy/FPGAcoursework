`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: game_fsm
// Description: Game flow state machine (states in game_states.vh).
//
//   Player 0 decides every transition and holds the scores; it sends state,
//   timer, scores, match_over and respawn_t in every Ethernet frame. Player 1
//   copies them, so both boards are always in the same state. Only the link
//   watchdog is local: a board that hears nothing can't copy anything.
//
//   Buttons arrive as toggle bits that flip once per press (one set from each
//   board). A request is "my bit or the other board's bit changed": a frame
//   lost on the link can't lose a press, and both players pressing at once is
//   one request, not two that cancel. A request the current state has no use
//   for is dropped.
//
//   LOST  --frames arrive-->  MENU
//   MENU  --BTNU--> COUNT (new match if the last one is over)
//         --BTNC--> COUNT (new match)      --BTND--> EDIT
//   EDIT  --BTND--> COUNT (new match: "EDIT MAP & RESTART")
//   COUNT --timer 0--> PLAY                --BTNU--> MENU
//   PLAY  --a board out of lives--> ROUND  --BTNU--> MENU
//   ROUND --timer 0--> VICT if a score is 5, else COUNT (respawn)
//   VICT  --timer 0--> MENU
//   any   --no frame for 50 ms--> LOST
//////////////////////////////////////////////////////////////////////////////////

module game_fsm (
    input            clk,
    input            rst,              // active low
    input            player,           // 0 = decides, 1 = copies player 0
    input            tick,             // 60 Hz enable, times COUNT / ROUND / VICT
    input            link_lost,        // no good frame for 50 ms
    input      [2:0] req_my,           // toggle bits {edit BTND, new game BTNC, pause BTNU}
    input      [2:0] req_two,          // the other board's toggle bits
    input      [1:0] my_lives,         // player 0's lives (used by player 0 only)
    input      [1:0] two_lives,        // player 1's lives, from the link
    // last frame from player 0 (used by player 1 only)
    input      [2:0] rx_state,
    input      [8:0] rx_timer,
    input      [5:0] rx_scores,        // {p1_score, p0_score}
    input            rx_match_over,
    input            rx_respawn_t,
    output reg [2:0] state      = 3'd0,
    output reg [8:0] timer      = 9'd0,
    output reg [2:0] p0_score   = 3'd0,
    output reg [2:0] p1_score   = 3'd0,
    output reg       match_over = 1'b0,   // someone reached 5: next CONTINUE is a new match
    output reg       respawn_t  = 1'b0    // flips on every respawn; both boards respawn on a flip
);
    `include "game_states.vh"

    localparam [8:0] T_COUNT = 9'd120,    // 2 s at 60 Hz
                     T_ROUND = 9'd120,
                     T_VICT  = 9'd300;    // 5 s
    localparam [2:0] WIN     = 3'd5;

    reg  [2:0] my_q = 3'd0, two_q = 3'd0;
    wire [2:0] req      = (req_my ^ my_q) | (req_two ^ two_q);   // one-clock request pulses
    wire       pause_rq = req[0];
    wire       new_rq   = req[1];
    wire       edit_rq  = req[2];
    wire       out      = (my_lives == 2'd0) || (two_lives == 2'd0);

    // Only data, no state change: every transition is written out in the case below.
    task reset_match;
        begin
            p0_score   <= 3'd0;
            p1_score   <= 3'd0;
            match_over <= 1'b0;
            respawn_t  <= ~respawn_t;
        end
    endtask

    always @(posedge clk) begin
        my_q  <= req_my;      // every request is seen for one clock, then consumed
        two_q <= req_two;

        if (!rst) begin
            state      <= S_LOST;
            timer      <= 9'd0;
            p0_score   <= 3'd0;
            p1_score   <= 3'd0;
            match_over <= 1'b0;
            respawn_t  <= 1'b0;
        end else if (player) begin
            state      <= link_lost ? S_LOST : rx_state;
            timer      <= rx_timer;
            {p1_score, p0_score} <= rx_scores;
            match_over <= rx_match_over;
            respawn_t  <= rx_respawn_t;
        end else if (link_lost) begin
            state <= S_LOST;
        end else case (state)
            S_LOST:  state <= S_MENU;

            S_MENU:  if (edit_rq)                                 state <= S_EDIT;
                     else if (new_rq || (pause_rq && match_over)) begin
                         reset_match;
                         state <= S_COUNT;
                         timer <= T_COUNT;
                     end
                     else if (pause_rq) begin
                         if (out) respawn_t <= ~respawn_t;        // link dropped mid round-end: finish that round
                         state <= S_COUNT;
                         timer <= T_COUNT;
                     end

            S_EDIT:  if (edit_rq) begin
                         reset_match;
                         state <= S_COUNT;
                         timer <= T_COUNT;
                     end

            S_COUNT: if (pause_rq)          state <= S_MENU;
                     else if (timer == 0)   state <= S_PLAY;
                     else if (tick)         timer <= timer - 9'd1;

            S_PLAY:  if (pause_rq)          state <= S_MENU;
                     else if (out) begin                          // survivor scores; both out = draw
                         if (my_lives  != 2'd0) p0_score <= p0_score + 3'd1;
                         if (two_lives != 2'd0) p1_score <= p1_score + 3'd1;
                         state <= S_ROUND;
                         timer <= T_ROUND;
                     end

            S_ROUND: if (timer == 0) begin
                         if (p0_score == WIN || p1_score == WIN) begin
                             state      <= S_VICT;
                             timer      <= T_VICT;
                             match_over <= 1'b1;
                         end else begin
                             respawn_t <= ~respawn_t;
                             state     <= S_COUNT;
                             timer     <= T_COUNT;
                         end
                     end else if (tick) timer <= timer - 9'd1;

            S_VICT:  if (timer == 0)        state <= S_MENU;
                     else if (tick)         timer <= timer - 9'd1;

            default: state <= S_LOST;
        endcase
    end
endmodule
