// sim_rom_stubs.v - empty stand-ins for the Vivado ROM IPs, for simulating outside Vivado
// (iverilog). The pixels are always black; tb_marble_fsm only tests the marble logic.
// Do NOT add this to the Vivado project: the real IPs define the same module names.
module floor_rom (input clka, input [15:0] addra, output [11:0] douta); assign douta = 12'd0; endmodule
module lava_rom  (input clka, input [15:0] addra, output [11:0] douta); assign douta = 12'd0; endmodule
module ice_rom   (input clka, input [15:0] addra, output [11:0] douta); assign douta = 12'd0; endmodule
module wall_rom  (input clka, input [15:0] addra, output [11:0] douta); assign douta = 12'd0; endmodule
module marble (input clka, input [15:0] addra, output [11:0] douta,
               input clkb, input [15:0] addrb, output [11:0] doutb);
    assign douta = 12'd0;
    assign doutb = 12'd0;
endmodule
