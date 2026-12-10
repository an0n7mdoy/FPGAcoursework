// game_states.vh - game flow states, shared by game_fsm, game_top, top and the testbench.
// Include inside a module body.
localparam [2:0] S_LOST  = 3'd0,   // link down: frozen, "ETHERNET CABLE NOT CONNECTED"
                 S_MENU  = 3'd1,   // pause menu, screen dimmed
                 S_EDIT  = 3'd2,   // map config (PCB keypad, BTNR = reset map)
                 S_COUNT = 3'd3,   // 2 s get-ready: marbles frozen and flashing
                 S_PLAY  = 3'd4,   // physics on
                 S_ROUND = 3'd5,   // 2 s round end: the loser cracks and breaks
                 S_VICT  = 3'd6;   // 5 s victory screen
