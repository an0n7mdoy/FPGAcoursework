# ------------------------------------------------------------------------------
# create_project.tcl - build a fresh Vivado project for the marble game,
# including the Clocking Wizard and every Block Memory Generator ROM.
#
# Run from the repo folder, either:
#   Vivado GUI : Tools -> Run Tcl Script...  (pick this file)
#   Tcl console: source C:/path/to/repo/create_project.tcl
#   Command line: vivado -mode batch -source create_project.tcl
#
# The project is created in <repo>/vivado_proj (deleted and rebuilt each run).
# ------------------------------------------------------------------------------

set proj_name marble_clash
set part      xc7a100tcsg324-1                ;# Nexys4 DDR (Artix-7 100T)

# Folder this script lives in = the repo folder
set root     [file normalize [file dirname [info script]]]
set proj_dir [file join $root vivado_proj]

create_project $proj_name $proj_dir -part $part -force
set_property target_language Verilog [current_project]

# ---------------- sources ----------------
add_files -norecurse [list \
    [file join $root top.v]          \
    [file join $root game_top.v]     \
    [file join $root game_fsm.v]     \
    [file join $root drawcon.v]      \
    [file join $root arena_draw.v]   \
    [file join $root round_end_fx.v] \
    [file join $root end_screen.v]   \
    [file join $root dash_trail.v]   \
    [file join $root edit_overlay.v] \
    [file join $root tile_map.v]     \
    [file join $root info_bar.v]     \
    [file join $root vga.v]          \
    [file join $root adxl362_ctrl.v] \
    [file join $root rmii_rx.v]      \
    [file join $root rmii_tx.v]      \
    [file join $root seg7_hex.v]     \
    [file join $root pause_menu.v]   \
    [file join $root map_scanner.v]  \
	[file join $root eth_warning.v]  \
    [file join $root eth_crc32.vh]   \
    [file join $root game_states.vh] \
]

set_property file_type {Verilog Header} [get_files {eth_crc32.vh game_states.vh}]
set_property include_dirs [list $root] [get_filesets sources_1]
set_property top top [get_filesets sources_1]

# ---------------- testbenches ----------------
add_files -fileset sim_1 -norecurse [file join $root tb_game_fsm.v]
add_files -fileset sim_1 -norecurse [file join $root tb_marble_fsm.v]   ;# not sim_rom_stubs.v: Vivado has the real ROM IPs
set_property include_dirs [list $root] [get_filesets sim_1]
set_property top tb_game_fsm [get_filesets sim_1]

add_files -fileset constrs_1 -norecurse [file join $root constr.xdc]
add_files -norecurse [file join $root warp.mem]
add_files -norecurse [file join $root shadow.mem]

# ---------------- Clocking Wizard (clk_wiz_0) ----------------
# clk_out1 = 50 MHz (system), clk_out2 = 50 MHz @ 45 deg (Ethernet PHY),
# clk_out3 = 106.47 MHz requested (pixel clock, Vivado gives 106.25), locked on.
create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_0
set_property -dict [list \
    CONFIG.PRIMITIVE                  {MMCM}    \
    CONFIG.PRIM_IN_FREQ               {100.000} \
    CONFIG.NUM_OUT_CLKS               {3}       \
    CONFIG.CLKOUT2_USED               {true}    \
    CONFIG.CLKOUT3_USED               {true}    \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {50.000}  \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {50.000}  \
    CONFIG.CLKOUT2_REQUESTED_PHASE    {45.000}  \
    CONFIG.CLKOUT3_REQUESTED_OUT_FREQ {106.470} \
    CONFIG.USE_RESET                  {false}   \
    CONFIG.USE_LOCKED                 {true}    \
] [get_ips clk_wiz_0]

# ---------------- Block Memory Generator ROMs ----------------
# All 12-bit, Always Enabled, NO output register (1 clock of latency).
# drawcon relies on that 1-clock latency.

# Single-port ROM: ports clka, addra, douta
proc make_rom {name depth coe} {
    create_ip -name blk_mem_gen -vendor xilinx.com -library ip -module_name $name
    set_property -dict [list \
        CONFIG.Memory_Type                                {Single_Port_ROM} \
        CONFIG.Write_Width_A                              {12}              \
        CONFIG.Read_Width_A                               {12}              \
        CONFIG.Write_Depth_A                              $depth            \
        CONFIG.Enable_A                                   {Always_Enabled}  \
        CONFIG.Register_PortA_Output_of_Memory_Primitives {false}           \
        CONFIG.Load_Init_File                             {true}            \
        CONFIG.Coe_File                                   $coe              \
    ] [get_ips $name]
}

make_rom floor_rom  6400   [file join $root FLOOR.coe]
make_rom lava_rom 128000 [file join $root LAVA.coe]    ;# 80 x 1600 = 20 frames of 80 x 80
make_rom ice_rom 6400   [file join $root ICE.coe]
make_rom wall_rom  6400   [file join $root WALL.coe]

# Marble sprite: dual-port ROM (both marbles read it), ports clka/addra/douta + clkb/addrb/doutb
create_ip -name blk_mem_gen -vendor xilinx.com -library ip -module_name marble
set_property -dict [list \
    CONFIG.Memory_Type                                {Dual_Port_ROM}  \
    CONFIG.Write_Width_A                              {12}             \
    CONFIG.Read_Width_A                               {12}             \
    CONFIG.Write_Depth_A                              {2304}           \
    CONFIG.Write_Width_B                              {12}             \
    CONFIG.Read_Width_B                               {12}             \
    CONFIG.Enable_A                                   {Always_Enabled} \
    CONFIG.Enable_B                                   {Always_Enabled} \
    CONFIG.Register_PortA_Output_of_Memory_Primitives {false}          \
    CONFIG.Register_PortB_Output_of_Memory_Primitives {false}          \
    CONFIG.Load_Init_File                             {true}           \
    CONFIG.Coe_File                                   [file join $root MARBLE_FINAL.coe] \
    CONFIG.Fill_Remaining_Memory_Locations            {true}           \
    CONFIG.Remaining_Memory_Locations                 {FFF}            \
] [get_ips marble]

# ---------------- generate IP output products ----------------
generate_target all [get_ips]
foreach ip [get_ips] { create_ip_run $ip }

puts "Project ready: [file join $proj_dir $proj_name.xpr]"
puts "Next: Run Synthesis / Generate Bitstream (IP is synthesised automatically first)."
