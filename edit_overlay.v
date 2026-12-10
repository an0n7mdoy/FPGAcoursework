`timescale 1ns / 1ps

// Map-config overlays: the "board not connected" warning and the toast in the
// top right. on = this pixel belongs to an overlay (only while map_edit is high);
// rgb is that pixel's colour, mixed over scene_rgb where the overlay is see-through.
module edit_overlay (
    input         pixclk,
    input  [10:0] nx,                       // next pixel (curr_x + 1)
    input  [10:0] curr_y,
    input         map_edit,
    input         pcb_ok,
    input  [11:0] scene_rgb,                // what would be shown without the overlay
    output        on,
    output [11:0] rgb
);

// ---------------- map config: "board not connected" warning ----------------
// Light red text on a half-transparent dark band in the middle of the arena,
// only while map config is open and no PCB is plugged into either board.
// Two 32 px lines centred on x = 720; band x 392 - 1047, y 440 - 551
// (stays between the start-position marbles at x 200 and 1230).
wire w1_on, w2_on, w1_sh, w2_sh;
bar_text #(.X0(416), .Y0(456), .SH(2), .LEN(19)) t_w1   (.str("CONFIGURATION BOARD"), .x(nx), .y(curr_y), .on(w1_on));
bar_text #(.X0(512), .Y0(504), .SH(2), .LEN(13)) t_w2   (.str("NOT CONNECTED"),       .x(nx), .y(curr_y), .on(w2_on));
bar_text #(.X0(418), .Y0(458), .SH(2), .LEN(19)) t_w1_s (.str("CONFIGURATION BOARD"), .x(nx), .y(curr_y), .on(w1_sh));
bar_text #(.X0(514), .Y0(506), .SH(2), .LEN(13)) t_w2_s (.str("NOT CONNECTED"),       .x(nx), .y(curr_y), .on(w2_sh));
wire warn_box = (nx >= 11'd392) && (nx < 11'd1048) && (curr_y >= 11'd440) && (curr_y < 11'd552);

reg warn_txt_q = 1'b0, warn_sh_q = 1'b0, warn_box_q = 1'b0;   // registered: line up with curr_x
always @(posedge pixclk) begin
    warn_txt_q <= w1_on | w2_on;
    warn_sh_q  <= w1_sh | w2_sh;
    warn_box_q <= warn_box;
end

// ---------------- map config: advancement-style toast (top right) ----------------
// Box x 756 - 1423, y 116 - 227: 1 px outline, 3 px border, see-through body.
// Down-arrow ring icon (menu_icon from pause_menu.v) 72 px tall, spanning the three
// 16 px text lines (y 136 - 207): yellow title, then two white lines.
wire [10:0] xs = nx;                                         // toast is drawn in place, no slide-in

wire t_box = (xs >= 11'd756) && (xs < 11'd1424) && (curr_y >= 11'd116) && (curr_y < 11'd228);
wire t_mid = (xs >= 11'd757) && (xs < 11'd1423) && (curr_y >= 11'd117) && (curr_y < 11'd227);  // inside the outline
wire t_in  = (xs >= 11'd760) && (xs < 11'd1420) && (curr_y >= 11'd120) && (curr_y < 11'd224);  // inside the border

wire t_icon, t_ttl, t_sub, t_rst, t_ttl_sh, t_sub_sh, t_rst_sh;
menu_icon #(.X0(768), .Y0(136), .KIND(2), .PIX(6)) t_ic (.x(xs), .y(curr_y), .on(t_icon));
bar_text #(.X0(852), .Y0(136), .SH(1), .LEN(31)) t_tt   (.str("MAP CONFIGURATION MENU ENTERED!"),     .x(xs), .y(curr_y), .on(t_ttl));
bar_text #(.X0(852), .Y0(164), .SH(1), .LEN(18)) t_sb   (.str("PRESS DOWN TO EXIT"),                  .x(xs), .y(curr_y), .on(t_sub));
bar_text #(.X0(852), .Y0(192), .SH(1), .LEN(35)) t_rs   (.str("PRESS RIGHT TO RESET MAP TO DEFAULT"), .x(xs), .y(curr_y), .on(t_rst));
bar_text #(.X0(854), .Y0(138), .SH(1), .LEN(31)) t_tt_s (.str("MAP CONFIGURATION MENU ENTERED!"),     .x(xs), .y(curr_y), .on(t_ttl_sh));
bar_text #(.X0(854), .Y0(166), .SH(1), .LEN(18)) t_sb_s (.str("PRESS DOWN TO EXIT"),                  .x(xs), .y(curr_y), .on(t_sub_sh));
bar_text #(.X0(854), .Y0(194), .SH(1), .LEN(35)) t_rs_s (.str("PRESS RIGHT TO RESET MAP TO DEFAULT"), .x(xs), .y(curr_y), .on(t_rst_sh));

reg t_box_q = 1'b0, t_mid_q = 1'b0, t_in_q = 1'b0;
reg t_icon_q = 1'b0, t_ttl_q = 1'b0, t_sub_q = 1'b0, t_sh_q = 1'b0;
always @(posedge pixclk) begin
    t_box_q  <= t_box;   t_mid_q <= t_mid;   t_in_q  <= t_in;
    t_icon_q <= t_icon;  t_ttl_q <= t_ttl;   t_sub_q <= t_sub | t_rst;   // both white lines
    t_sh_q   <= t_ttl_sh | t_sub_sh | t_rst_sh;
end

// ---- colours ----
wire [11:0] dimmed   = (scene_rgb >> 1) & 12'h777;
wire [11:0] quarter  = (scene_rgb >> 2) & 12'h333;

wire [11:0] warn_rgb = warn_txt_q ? 12'hF66 :        // light red text
                       warn_sh_q  ? 12'h000 :        // text shadow
                                    dimmed;          // see-through dark band

// Advancement toast: text and icon solid, everything else see-through
wire [11:0] toast_rgb = t_icon_q ? 12'hFFF :         // icon
                        t_ttl_q  ? 12'hFF5 :         // yellow title
                        t_sub_q  ? 12'hFFF :         // white line
                        t_sh_q   ? 12'h000 :         // text shadows
                        t_in_q   ? dimmed  :         // body: tiles at half brightness (50% black over them)
                        t_mid_q  ? dimmed + 12'h333 :// border: half tiles + half grey
                                   quarter;          // outline: tiles at a quarter, a darker edge

assign on  = map_edit && (t_box_q || (!pcb_ok && warn_box_q));
assign rgb = t_box_q ? toast_rgb : warn_rgb;

endmodule
