`timescale 1ns / 1ps

// Map-config overlay: the "board not connected" warning. (The controls are
// shown in the info bar.) on = this pixel belongs to the warning (only while
// map_edit is high); rgb is its colour, mixed over scene_rgb where see-through.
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

// ---- colours ----
wire [11:0] dimmed   = (scene_rgb >> 1) & 12'h777;

wire [11:0] warn_rgb = warn_txt_q ? 12'hF66 :        // light red text
                       warn_sh_q  ? 12'h000 :        // text shadow
                                    dimmed;          // see-through dark band

assign on  = map_edit && !pcb_ok && warn_box_q;
assign rgb = warn_rgb;

endmodule
