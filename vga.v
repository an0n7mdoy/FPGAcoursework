`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 21.10.2022 13:35:16
// Design Name: 
// Module Name: vga
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module vga(
    input clk,
    input rst,
//    input [2:0] sw,
    input [3:0] draw_r,
    input [3:0] draw_g,
    input [3:0] draw_b,
    output [10:0] curr_x,
    output [10:0] curr_y,
    output [3:0] pix_r,
    output [3:0] pix_g,
    output [3:0] pix_b,
    output hsync,
    output vsync
    );
    
//internal signals
reg [10:0] hcount;
reg [9:0] vcount;
reg [10:0] curr_x_r;
reg [10:0] curr_y_r;


wire line_end = (hcount == 11'd1903);
wire frame_end = (vcount == 10'd931);
//wire pixclk; 

////clock generator
//    clk_wiz_0 inst
//    (
//        // Clock out ports
//        .clk_out1(pixclk),
//        // Clock in ports
//        .clk_in1(clk)
//    );


wire hsync_c        = ((hcount >= 11'd0) && (hcount <= 11'd151));
wire vsync_c        = ((vcount >= 10'd0) && (vcount <= 10'd2));
wire display_region = (hcount >= 11'd384) && (hcount <= 11'd1823) && (vcount >= 10'd31) && (vcount <= 10'd930);

// Colour and syncs all registered on the same edge: the pins change together,
// and drawcon's colour logic gets a full clock (it used to run straight to the pins).
// Everything is one clock later than hcount/vcount, so the picture doesn't move.
reg [3:0] pix_r_q = 4'd0, pix_g_q = 4'd0, pix_b_q = 4'd0;
reg       hsync_q = 1'b0, vsync_q = 1'b0;
always @(posedge clk) begin
    pix_r_q <= display_region ? draw_r : 4'b0000;
    pix_g_q <= display_region ? draw_g : 4'b0000;
    pix_b_q <= display_region ? draw_b : 4'b0000;
    hsync_q <= hsync_c;
    vsync_q <= vsync_c;
end

assign pix_r = pix_r_q;
assign pix_g = pix_g_q;
assign pix_b = pix_b_q;
assign hsync = hsync_q;
assign vsync = vsync_q;

//hcount synchronous
    always@(posedge clk) begin
        if (!rst)
            hcount <= 11'd0;
        else begin
            if(line_end) 
                hcount <= 11'd0;
            else
                hcount <= hcount + 11'd1;
        end
    end

//vcount synchronous
    always@(posedge clk) begin
        if (!rst)
            vcount <= 10'd0;
        else begin
            if(frame_end) begin
                vcount <= 10'd0;
            end else begin
                if(line_end) begin
                    vcount <= vcount + 1;
                end
            end
        end
    end

//curr_x synchronous
    always@(posedge clk) begin
        if (!rst)
            curr_x_r <= 11'd0;
        else begin
            if ((hcount >= 11'd384) && (hcount <= 11'd1824)) begin
                curr_x_r <= curr_x_r + 11'd1;
            end else begin
                curr_x_r <= 11'd0;
            end
        end
    end

//curr_y synchronous
    always@(posedge clk) begin 
        if(line_end) begin
            if((vcount >= 11'd31) && (vcount<= 11'd930)) begin
                curr_y_r <= curr_y_r + 1;
            end else begin
                curr_y_r <= 11'd0;
            end
        end
    end
    

assign curr_x = curr_x_r;
assign curr_y = curr_y_r;

endmodule
