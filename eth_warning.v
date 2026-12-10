`timescale 1ns / 1ps

// "ETHERNET CABLE / NOT CONNECTED" warning, same look as the map-config
// "CONFIGURATION BOARD / NOT CONNECTED" one (edit_overlay.v): light red text
// with a black shadow on a half-transparent dark band in the middle of the arena.
// Shown only while the game is being played (drawcon decides that with show).
// on / rgb are lined up with curr_x.
module eth_warning (
    input         pixclk,
    input  [10:0] nx,                       // next pixel (curr_x + 1)
    input  [10:0] curr_y,
    input         eth_ok,                   // 1 = link up (any clock domain, synced here)
    input         show,                     // 1 = game is playing, allowed to show
    input  [11:0] scene_rgb,                // what would be shown without the warning
    output        on,
    output [11:0] rgb
);

// eth_ok may come from another clock: two flip-flops in pixclk first
reg ok_s1 = 1'b1, ok_s2 = 1'b1;
always @(posedge pixclk) begin
    ok_s1 <= eth_ok;
    ok_s2 <= ok_s1;
end

// Two 32 px lines centred on x = 720; band x 392 - 1047, y 440 - 551
// (the same band as the configuration board warning).
wire e1_on, e2_on, e1_sh, e2_sh;
bar_text #(.X0(496), .Y0(456), .SH(2), .LEN(14)) t_e1   (.str("ETHERNET CABLE"), .x(nx), .y(curr_y), .on(e1_on));
bar_text #(.X0(512), .Y0(504), .SH(2), .LEN(13)) t_e2   (.str("NOT CONNECTED"),  .x(nx), .y(curr_y), .on(e2_on));
bar_text #(.X0(498), .Y0(458), .SH(2), .LEN(14)) t_e1_s (.str("ETHERNET CABLE"), .x(nx), .y(curr_y), .on(e1_sh));
bar_text #(.X0(514), .Y0(506), .SH(2), .LEN(13)) t_e2_s (.str("NOT CONNECTED"),  .x(nx), .y(curr_y), .on(e2_sh));
wire e_box = (nx >= 11'd392) && (nx < 11'd1048) && (curr_y >= 11'd440) && (curr_y < 11'd552);

reg e_txt_q = 1'b0, e_sh_q = 1'b0, e_box_q = 1'b0;   // registered: line up with curr_x
always @(posedge pixclk) begin
    e_txt_q <= e1_on | e2_on;
    e_sh_q  <= e1_sh | e2_sh;
    e_box_q <= e_box;
end

wire [11:0] dimmed = (scene_rgb >> 1) & 12'h777;

assign on  = show && !ok_s2 && e_box_q;
assign rgb = e_txt_q ? 12'hF66 :            // light red text
             e_sh_q  ? 12'h000 :            // text shadow
                       dimmed;              // see-through dark band

endmodule
