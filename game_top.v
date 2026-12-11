`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name: game_top
// Description: Marble movement driven by the on-board ADXL362 accelerometer.
//   - 24-bit signed fixed point, 8 fractional bits (1.0 px = 256)
//   - v += a ; pos += v   every 60 Hz tick
//   - friction when there is no tilt on an axis
//   - speed level (slow / normal / fast, shared by both boards) sets the
//     acceleration, max speed, friction and dash speed: see SPEED_SWITCHES.md
//   - game flow (menu, rounds, victory) comes from game_fsm: physics runs only in S_PLAY
//
//   Assumes clk = 100 MHz. For another clock change TICK_DIV = clk_hz / 60.
//////////////////////////////////////////////////////////////////////////////////

module game_top #(
    parameter integer TICK_DIV = 1666667,   // 100 MHz / 60 Hz
    parameter         INVERT_X = 1,         // flip tilt direction if it feels backwards
    parameter         INVERT_Y = 0,
    parameter         SWAP_XY  = 1          // swap sensor axes if board orientation differs
)(
    input pixclk,
    input clk,
    input rst,                  // active low
    input player,
    input [4:0] btn,
    input twohit,
    input [1:0] twolives,
    input [2:0] twoscore,
    input [7:0] twodash_cd,
    input [10:0] twopos_x, twopos_y,
    input signed [23:0] twovel_x, twovel_y,
    output [10:0] blkpos_x, blkpos_y,
    output reg signed [23:0] fvel_x, fvel_y,
    output reg blkhit,
    output reg [1:0] blklives,
    input  [2:0] blkscore,          // my score, kept by player 0's game_fsm
    output reg [7:0] blkdash_cd,
    output [3:0] pix_r,
    output [3:0] pix_g,
    output [3:0] pix_b,
    output hsync,
    output vsync,
    // accelerometer SPI
    input  ACL_MISO,
    output ACL_MOSI,
    output ACL_SCLK,
    output ACL_CSN,
    //map changing
    input [3:0] mrow,
    input [4:0] mcol,
    input mchange,
    input [1:0] mapreset,       // {other board, mine} reset-map toggle bits: a flip of either = reset
    input pcb_ok,
    output [359:0] map_out,     // my map, streamed to the other board when I have the PCB
    input          map_wr,      // one third of the PCB board's map arrived: copy it
    input  [1:0]   map_idx,     // which third: 0 = map[119:0], 1 = [239:120], 2 = [359:240]
    input  [119:0] map_chunk,
    // game flow, from game_fsm (states in game_states.vh)
    input  [2:0] state,
    input  [8:0] timer,             // COUNT / ROUND / VICT countdown, in ticks
    input        match_over,        // someone reached 5
    input        respawn_t,         // flips on every new round / new match: respawn
    output reg   tick,              // 60 Hz enable, also times game_fsm
    input  twoflash,
    output blkflash,
    input  [1:0] speed              // 0 = slow, 1 = normal, 2 = fast (same on both boards)
);

`include "game_states.vh"

reg [1:0] lives = 2'd3;
wire play     = (state == S_PLAY);
wire map_edit = (state == S_EDIT);
wire pause    = (state == S_MENU) || map_edit;
//internal wires
wire [3:0] draw_r;
wire [3:0] draw_g;
wire [3:0] draw_b;
wire [10:0] curr_x;
wire [10:0] curr_y;

// default map: loaded at power-up and by BTNR in map config (localparam: a reg initialiser must be constant)
localparam [359:0] map_def = {
        36'hA401A401A,   //[359:324] 9  LL#....#LL#....#LL
        36'h8003FC002,   //[323:288] 8  L......WWWW......L
        36'h404000101,   //[287:252] 7  #...#........#...#
        36'h8143FC142,   //[251:216] 6  L..##..WWWW..##..L
        36'h4001A4001,   //[215:180] 5  #......#LL#......#
        36'h4001A4001,   //[179:144] 4  #......#LL#......#
        36'h8143FC142,   //[143:108] 3  L..##..WWWW..##..L
        36'h404000101,   //[107:72 ] 2  #...#........#...#
        36'h8003FC002,   //[71 :36 ] 1  L......WWWW......L
        36'hA401A401A    //[35 :0  ] 0  LL#....#LL#....#LL
    };
reg [359:0] map = map_def;
assign map_out = map;


//------------------------------------------------------------------
// Accelerometer
//------------------------------------------------------------------
wire signed [7:0] acl_x, acl_y;

adxl362_ctrl #(.CLK_DIV(25)) acl_inst (
    .clk(clk),
    .rst_n(rst),
    .miso(ACL_MISO),
    .mosi(ACL_MOSI),
    .sclk(ACL_SCLK),
    .csn(ACL_CSN),
    .ax(acl_x),
    .ay(acl_y)
);

//------------------------------------------------------------------
// 60 Hz physics tick (enable pulse in the clk domain)
//------------------------------------------------------------------
reg [20:0] tick_cnt;

always @(posedge clk) begin
    if (!rst) begin
        tick_cnt <= 0;
        tick     <= 0;
    end else if (tick_cnt == TICK_DIV-1) begin
        tick_cnt <= 0;
        tick     <= 1;
    end else begin
        tick_cnt <= tick_cnt + 1;
        tick     <= 0;
    end
end

wire [7:0] idx = mrow * 5'd18 + mcol;
reg changing_q;
// each bit checked on its own, so both players pressing at once still resets
reg [1:0] mr_q = 2'b00;
always @(posedge clk) mr_q <= mapreset;
wire mr = |(mapreset ^ mr_q);
always @(posedge clk) begin
    if (mr)   // BTNR in map config on either board: back to the default map
        map <= map_def;
    else if (map_wr && map_idx != 2'd3)   // the board with the PCB owns the map: its copy wins
        map[map_idx * 120 +: 120] <= map_chunk;
    else if (tick && map_edit ) begin
        changing_q <= mchange;
        if (mchange && !changing_q && mrow < 4'd10 && mcol < 5'd18)   // one step per press, ignore out-of-range
            map[{idx, 1'b0} +: 2] <= map[{idx, 1'b0} +: 2] + 2'd1;   // . → # → L → W → .
    end
end

// respawn_t flips on every new round and new match (player 0 decides, player 1 copies it)
reg  resp_q = 1'b0;
always @(posedge clk) resp_q <= respawn_t;
wire respawn = respawn_t ^ resp_q;


//------------------------------------------------------------------
// Tilt -> acceleration
//   deadzone 3 counts (~3 deg), saturates at 48 counts (~48 deg).
//   MUL fixed-point units per count (set by the speed level below)
//------------------------------------------------------------------
localparam signed [8:0] DEADZONE = 9'sd3;
localparam signed [8:0] TILT_MAX = 9'sd48;

function signed [8:0] shape;
    input signed [8:0] t;
    begin
        if      (t >  TILT_MAX) shape =   TILT_MAX - DEADZONE;
        else if (t >  DEADZONE) shape =   t - DEADZONE;
        else if (t < -TILT_MAX) shape = -(TILT_MAX - DEADZONE);
        else if (t < -DEADZONE) shape =   t + DEADZONE;
        else                    shape = 9'sd0;
    end
endfunction

// Calibration: hold the board flat and still, press BTNR to store the zero point
reg signed [7:0] off_x = 8'sd0, off_y = 8'sd0;
reg r_prev = 1'b0;
always @(posedge clk) begin
    r_prev <= btn[3];
    if (!rst) begin
        off_x <= 8'sd0;
        off_y <= 8'sd0;
    end else if (btn[3] && !r_prev && !pause) begin   // btn[3] = BTNR
        off_x <= acl_x;
        off_y <= acl_y;
    end
end

wire signed [8:0] cal_x = acl_x - off_x;
wire signed [8:0] cal_y = acl_y - off_y;
wire signed [8:0] ext_x = SWAP_XY ? cal_y : cal_x;
wire signed [8:0] ext_y = SWAP_XY ? cal_x : cal_y;

wire signed [8:0] tilt_x = INVERT_X ? -ext_x : ext_x;
wire signed [8:0] tilt_y = INVERT_Y ? -ext_y : ext_y;

wire signed [8:0] shp_x = shape(tilt_x);
wire signed [8:0] shp_y = shape(tilt_y);
wire act_x = (shp_x != 0);
wire act_y = (shp_y != 0);
wire diag  = act_x & act_y;

// acceleration multiplier for each speed level (2 = the original feel); keep each at 22 or less
// full tilt = 45 counts * MUL / 256 px/frame^2: 2 -> 0.35, 3 -> 0.53, 4 -> 0.70
localparam signed [5:0] MUL_SLOW = 6'sd1,
                        MUL_NORM = 6'sd2,
                        MUL_FAST = 6'sd5;
wire signed [5:0]  mul       = (speed == 2'd0) ? MUL_SLOW :
                               (speed == 2'd2) ? MUL_FAST : MUL_NORM;
wire signed [10:0] acc_x_lin = shp_x * mul;
wire signed [10:0] acc_y_lin = shp_y * mul;
wire signed [22:0] acc_x_dg  = acc_x_lin * 12'sd181;
wire signed [22:0] acc_y_dg  = acc_y_lin * 12'sd181;

// Registered: the tilt is only used once per 60 Hz tick, so one clock of delay changes
// nothing, and the calibration -> shape -> x181 multiply chain leaves the physics path.
reg signed [10:0] acc_x = 11'sd0, acc_y = 11'sd0;
reg               act_xq = 1'b0, act_yq = 1'b0;     // act_x / act_y, lined up with acc_x / acc_y
always @(posedge clk) begin
    acc_x  <= diag ? (acc_x_dg >>> 8) : acc_x_lin;
    acc_y  <= diag ? (acc_y_dg >>> 8) : acc_y_lin;
    act_xq <= act_x;
    act_yq <= act_y;
end

//------------------------------------------------------------------
// Physics constants (1.0 px = 256)
//------------------------------------------------------------------
localparam signed [23:0] X_MIN  = 24'sd6144;    // 24 px
localparam signed [23:0] X_MAX  = 24'sd362496;  // 1440-24 px
localparam signed [23:0] Y_MIN  = 24'sd31744;   // 100+24 px
localparam signed [23:0] Y_MAX  = 24'sd224256;  // 900-24 px

// dash speed for each speed level, 256 = 1 px/frame. Scaled like the acceleration
// (MUL 2 : 3 : 4), so a dash feels the same size next to normal movement at every
// level. Keep each at 8000 or less (dvx / dvy are 14-bit signed).
localparam [12:0] DASH_SLOW = 13'D2600,     // ~14 px/frame (the original)
                  DASH_NORM = 13'd3600,     // ~21 px/frame
                  DASH_FAST = 13'd7800;     // ~28 px/frame
wire [12:0] dash_v = (speed == 2'd0) ? DASH_SLOW :
                     (speed == 2'd2) ? DASH_FAST : DASH_NORM;
wire signed [27:0] DASH2 = $signed({15'd0, dash_v}) * $signed({15'd0, dash_v});   // dash speed squared

// friction when there is no tilt: each frame v loses v / 2^FRIC_*, so a bigger
// number = less friction (slides further). 6 = the original feel (keeps 63/64).
//   4 -> keeps 15/16   5 -> 31/32   6 -> 63/64   7 -> 127/128   8 -> 255/256
localparam [3:0] FRIC_SLOW = 4'd7,       
                 FRIC_NORM = 4'd5,
                 FRIC_FAST = 4'd4;
wire [3:0] fsh = (speed == 2'd0) ? FRIC_SLOW :
                 (speed == 2'd2) ? FRIC_FAST : FRIC_NORM;

// snap to zero at very low speed. v / 2^sh is rounded away from zero, the same
// for both directions: a plain v >>> sh rounds down, which is 0 for a small
// positive v (the marble would creep right / down forever).
function signed [23:0] fric;
    input signed [23:0] v;
    input [3:0]         sh;
    reg   signed [23:0] d;
    begin
        d = v[23] ? (v >>> sh) : -((-v) >>> sh);
        if (v < 24'sd16 && v > -24'sd16) fric = 24'sd0;
        else                             fric = v - d;
    end
endfunction

//// max speed for each speed level, 256 = 1 px/frame. Both boards always share the
//// level, so both marbles get the same cap. Scaled like the acceleration (1 : 2 : 3).
//// On a diagonal each axis is capped at 181/256 of it, so the total stays the same.
//localparam signed [23:0] VMAX_SLOW = 24'sd410,    // 1.6 px/frame
//                         VMAX_NORM = 24'sd819,    // 3.2 px/frame
//                         VMAX_FAST = 24'sd1229;   // 4.8 px/frame
//wire signed [23:0] vmax   = (speed == 2'd0) ? VMAX_SLOW :
//                            (speed == 2'd2) ? VMAX_FAST : VMAX_NORM;
//wire signed [31:0] vmax_d = vmax * 32'sd181;                 // diagonal cap * 256
//wire signed [23:0] vlim   = diag ? (vmax_d >>> 8) : vmax;    // cap for each axis this frame

// tilting: v + a, but tilting can't push past the cap. If the marble is already
// faster (just dashed or got bumped) it slows down by friction, not straight to
// the cap, so a dash still carries. Tilting against the motion always works.
function signed [23:0] accel;
    input signed [23:0] v;
    input signed [10:0] a;
    input signed [23:0] lim;
    input [3:0]         sh;
    reg   signed [23:0] n, f;
    begin
        n = v + a;
        f = fric(v, sh);
        if      (a > 0 && n >  lim) accel = (f >  lim) ? f :  lim;
        else if (a < 0 && n < -lim) accel = (f < -lim) ? f : -lim;
        else                        accel = n;
    end
endfunction

reg signed [13:0] dvx, dvy;
wire signed [27:0] dmag2 = dvx*dvx + dvy*dvy;
always @(posedge clk) begin
    if (tick) begin                                  // start again each tick with the latest tilt
        dvx <= 0;
        dvy <= 0;
    end else if (dmag2 < DASH2) begin
        dvx <= dvx + tilt_x;                         // one step along the tilt
        dvy <= dvy + tilt_y;
    end
end

//------------------------------------------------------------------
// Marble FSM. Steps only on a 60 Hz tick in S_PLAY: in every other game state the
// marble is frozen where it is, and on CONTINUE it carries on in the same state.
//   READY   --BTNL while tilting-->              DASHING  (dash_cd = 180)
//   DASHING --40 ticks (dash_cd down to 140)-->  COOLDOWN
//   COOLDOWN --140 ticks (dash_cd down to 0)-->  READY
//   any     --lava, or hit on the last life-->   DEAD     (stops moving)
//   any     --respawn (new round / match)-->     READY
// Invulnerability (inv_cd) is a separate timer: it can run in READY, DASHING or COOLDOWN.
// dash_cd still counts down: it draws the dash bar and goes to the other board.
//------------------------------------------------------------------
localparam [1:0] M_READY = 2'd0, M_DASHING = 2'd1, M_COOLDOWN = 2'd2, M_DEAD = 2'd3;
reg [1:0] mstate = M_READY;

reg dash;
reg dash_prev;
reg [7:0] dash_cd; 

wire dashing = (mstate == M_DASHING);
wire twodash = (twodash_cd > 8'd140);
reg [5:0] inv_cd;
assign blkflash = (inv_cd != 0) || (state == S_COUNT);   // invulnerable or getting ready

reg signed [23:0] pos_x, pos_y;
reg signed [23:0] nvx, nvy;
reg signed [23:0] fvx, fvy, vel_x, vel_y;
wire signed [11:0] dx  = $signed({1'b0, twopos_x}) - $signed({1'b0, blkpos_x});
wire signed [11:0] dy  = $signed({1'b0, twopos_y}) - $signed({1'b0, blkpos_y});
localparam signed [23:0] R_SQ = 24'sd2500; //50^2
wire signed [23:0] d2  = dx*dx + dy*dy;
wire hit = (d2 <= R_SQ);
wire hit_any = hit || twohit;

// Touching: no step towards the other marble on an axis it sits along (within ~63 deg of it).
// Its velocity can't be trusted for this: a marble pinned on a wall reports one it never moves at.
wire [11:0] adx = dx[11] ? -dx : dx;
wire [11:0] ady = dy[11] ? -dy : dy;
wire push_x = hit && ((dx > 0 && vel_x > 0) || (dx < 0 && vel_x < 0)) && ({adx, 1'b0} >= ady);
wire push_y = hit && ((dy > 0 && vel_y > 0) || (dy < 0 && vel_y < 0)) && ({ady, 1'b0} >= adx);

localparam [1:0] T_SPIKE = 2'd1, T_LAVA = 2'd2, T_PUDDLE = 2'd3;   // must match tile_map.v

// leading edge after this tick's step; 2 points per axis at ±16 px off centre
wire [10:0] ax = blkpos_x + vel_x[18:8];
wire [10:0] ay = blkpos_y + vel_y[18:8];
wire [10:0] lx = vel_x[23] ? ax - 11'd25 : ax + 11'd25;
wire [10:0] ly = vel_y[23] ? ay - 11'd25 : ay + 11'd25;

wire [1:0] t_mid, tx0, tx1, ty0, ty1;
tile_map map_mid (.clk(clk), .px(blkpos_x),          .py(blkpos_y),          .tile_type(t_mid), .in_map(), .u(), .v(), .map(map));
tile_map map_x0  (.clk(clk), .px(lx),                .py(blkpos_y - 11'd16), .tile_type(tx0),   .in_map(), .u(), .v(), .map(map));
tile_map map_x1  (.clk(clk), .px(lx),                .py(blkpos_y + 11'd16), .tile_type(tx1),   .in_map(), .u(), .v(), .map(map));
tile_map map_y0  (.clk(clk), .px(blkpos_x - 11'd16), .py(ly),                .tile_type(ty0),   .in_map(), .u(), .v(), .map(map));
tile_map map_y1  (.clk(clk), .px(blkpos_x + 11'd16), .py(ly),                .tile_type(ty1),   .in_map(), .u(), .v(), .map(map));

wire in_lava = (t_mid == T_LAVA);
wire on_ice  = (t_mid == T_PUDDLE);
// shortcut: box-like corners, so it can bounce up to ~6 px before a wall corner; add a centre probe if that shows
wire wall_x  = (tx0 == T_SPIKE) || (tx1 == T_SPIKE);
wire wall_y  = (ty0 == T_SPIKE) || (ty1 == T_SPIKE);

// move 3 clocks after tick: vel_x/vel_y hold this tick's velocity and tile_map (1 clock late) has caught up
reg [2:0] tick_sr;
always @(posedge clk) tick_sr <= {tick_sr[1:0], tick};
wire move = tick_sr[2];
always @(posedge clk) begin
    if (tick) blklives <= lives;                      // what game_fsm and the other board see

    // new round / new match (respawn_t flipped): back to the start, nothing carried over
    if (!rst || respawn) begin
        lives    <= 2'd3;
        blklives <= 2'd3;                             // so the first frames don't say "0 lives"
        pos_x <= player ? 24'sd314880 : 24'sd51200;   // 1230 / 200 px
        pos_y <= 24'sd128000;                         // 500 px
        vel_x <= 24'sd0;
        vel_y <= 24'sd0;
        mstate     <= M_READY;
        dash_prev  <= 1;
        dash_cd    <= 0;
        inv_cd     <= 0;
        blkhit     <= 0;
        blkdash_cd <= 0;
    end else if (tick && play && mstate != M_DEAD) begin

        dash = (mstate == M_READY) && btn[2] && !dash_prev && (act_xq || act_yq);    // BTNL, new press only
        dash_prev <= btn[2];
        case (mstate)
            M_READY:    if (dash) begin
                            mstate  <= M_DASHING;
                            dash_cd <= 8'd180;
                        end
            M_DASHING:  begin
                            dash_cd <= dash_cd - 1;
                            if (dash_cd == 8'd141) mstate <= M_COOLDOWN;
                        end
            M_COOLDOWN: begin
                            dash_cd <= dash_cd - 1;
                            if (dash_cd == 8'd1) mstate <= M_READY;
                        end
            default:    ;
        endcase

        if (!dashing && twodash && hit_any && inv_cd == 0) begin
            lives  <= lives - 1;
            inv_cd <= 6'd60;                             // 1 s
            if (lives == 2'd1) mstate <= M_DEAD;
        end else if (inv_cd != 0) inv_cd <= inv_cd - 1;

        // ---- X axis ----
        
        
        nvx = on_ice ? vel_x : (act_xq ? (vel_x + acc_x) : fric(vel_x, fsh));
        
        if (dash) nvx = dvx;

        fvx = nvx;
        if (hit_any && ((dx > 0 && nvx > twovel_x) || (dx < 0 && nvx < twovel_x))) begin 
            if (dashing & ~twodash) begin
                nvx = 0;
            end else begin
                // bounciness e = 0.5: v₁′ = [ (1 - e)·v₁ + (1 + e)·v₂ ] / 2 = (v_me + 3·v_them)/4 
               // nvx = (nvx + twovel_x + (twovel_x <<< 1)) >>> 2;       
  
                nvx = (nvx + (twovel_x <<< 3) - twovel_x) >>> 3;
            end
        end

        // ---- Y axis ----
        
        nvy =  on_ice ? vel_y : (act_yq ? (vel_y + acc_y) : fric(vel_y, fsh));
        
        if (dash) nvy = dvy;
        
        fvy = nvy;
        if (hit_any && ((dy > 0 && nvy > twovel_y) || (dy < 0 && nvy < twovel_y))) begin 
            if (dashing & ~twodash) begin
                nvy = 0;
            end else begin
                // bounciness e = 0.5: v₁′ = [ (1 - e)·v₁ + (1 + e)·v₂ ] / 2 = (v_me + 3·v_them)/4 
                //nvy = (nvy + twovel_y + (twovel_y <<< 1)) >>> 2;
            
                nvy = (nvy + (twovel_y <<< 3) - twovel_y) >>> 3;
            end 
        end
        
        fvel_x <= fvx; fvel_y <= fvy;
        vel_x  <= nvx; vel_y  <= nvy;
        blkhit <= hit;
        blkdash_cd <= dash_cd;
        if (in_lava) begin                           // after the hit above, so lava always wins
            lives  <= 0;
            mstate <= M_DEAD;
        end
    end else if (move && play && mstate != M_DEAD) begin
        // each axis on its own: if its step would put the edge in a wall (or off the arena), bounce instead of moving
        if (wall_x || pos_x + vel_x < X_MIN || pos_x + vel_x > X_MAX) vel_x <= -(vel_x >>> 1);
        else if (!push_x)                                             pos_x <= pos_x + vel_x;
        if (wall_y || pos_y + vel_y < Y_MIN || pos_y + vel_y > Y_MAX) vel_y <= -(vel_y >>> 1);
        else if (!push_y)                                             pos_y <= pos_y + vel_y;
    end
end

// integer part of the position goes to the renderer
assign blkpos_x = pos_x[18:8];
assign blkpos_y = pos_y[18:8];

// While the map is being configured, draw both marbles at their start positions
// (P1 at 200, 500 and P2 at 1230, 500) so you can see where they will spawn.
// Only the picture changes: the real positions are untouched, so CONTINUE
// carries on from where the marbles actually were.
wire [10:0] my_start_x  = player ? 11'd1230 : 11'd200;
wire [10:0] two_start_x = player ? 11'd200  : 11'd1230;

drawcon drawcon_inst(
    .pixclk(pixclk),
    .player(player),
    .blkpos_x(map_edit ? my_start_x  : blkpos_x),
    .blkpos_y(map_edit ? 11'd500     : blkpos_y),
    .twopos_x(map_edit ? two_start_x : twopos_x),
    .twopos_y(map_edit ? 11'd500     : twopos_y),
    .draw_r(draw_r),
    .draw_g(draw_g),
    .draw_b(draw_b),
    .curr_x(curr_x),
    .curr_y(curr_y),
    .my_lives(blklives),
    .my_score(blkscore),
    .two_lives(twolives),
    .two_score(twoscore),
    .my_dash_cd(dash_cd),
    .two_dash_cd(twodash_cd),
    .map(map),
    .dim(state == S_MENU),
    .map_edit(map_edit),
    .round_cd(state == S_ROUND ? timer[6:0] : 7'd0),
    .flashing(blkflash),
    .two_flashing(twoflash && !map_edit),
    .pcb_ok(pcb_ok),
    .game_over((state == S_VICT) || (state == S_MENU && match_over)),   // victory screen stays behind the menu
    .vic_cd(state == S_VICT ? timer : 9'd0),
    .eth_ok(state != S_LOST),
    .speed(speed)
);
vga vga_inst(
    .clk(pixclk),
    .rst(rst),
    .draw_r(draw_r),
    .draw_g(draw_g),
    .draw_b(draw_b),
    .pix_r(pix_r),
    .pix_g(pix_g),
    .pix_b(pix_b),
    .curr_x(curr_x),
    .curr_y(curr_y),
    .hsync(hsync),
    .vsync(vsync)
);

endmodule
