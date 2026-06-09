module vga_colorbar 
(
    input   wire        sys_clk,
    input   wire        sys_rst_n,

    // SPI Pins
    input   wire        spi_cs,
    input   wire        spi_sclk,
    input   wire        spi_mosi,

    output  wire        hsync,
    output  wire        vsync,
    output  wire [15:0] vga_rgb
);
wire vga_clk;
wire locked ;
wire rst_n;
wire [9:0]  pix_x;
wire [9:0]  pix_y;
wire [15:0] pix_data;

// SPI shadow register wires
wire [31:0] param_phase;
wire [15:0] param_kx;
wire [15:0] param_k1z;
wire [15:0] param_k2z;
wire [15:0] param_E_inc;
wire [15:0] param_E_ref;
wire [15:0] param_E_tra;
wire [15:0] param_alpha;
wire        param_is_TIR;

assign rst_n=(locked&&sys_rst_n);

clk_gen	clk_gen_inst 
(
	.areset ( ~sys_rst_n ),
	.inclk0 ( sys_clk ),
	.c0 (vga_clk),
	.locked ( locked )
);

vga_ctrl  vga_ctrl_inst
(
    .vga_clk(vga_clk),
    .sys_rst_n(rst_n),
    .pix_data(pix_data),

    .pix_x(pix_x),
    .pix_y(pix_y),
    .hsync(hsync),
    .vsync(vsync),
    .vga_rgb(vga_rgb)
);

// SPI Shadow Receiver Instance
spi_shadow_receiver spi_shadow_receiver_inst
(
    .clk          (sys_clk),
    .rst_n        (rst_n),
    
    .spi_cs       (spi_cs),
    .spi_sclk     (spi_sclk),
    .spi_mosi     (spi_mosi),
    
    .vga_vsync    (vsync),
    
    .param_phase  (param_phase),
    .param_kx     (param_kx),
    .param_k1z    (param_k1z),
    .param_k2z    (param_k2z),
    .param_E_inc  (param_E_inc),
    .param_E_ref  (param_E_ref),
    .param_E_tra  (param_E_tra),
    .param_alpha  (param_alpha),
    .param_is_TIR (param_is_TIR)
);

vga_wave_renderer vga_wave_renderer_inst
(
    .vga_clk    (vga_clk),
    .sys_rst_n  (sys_rst_n),
    .pix_x      (pix_x),
    .pix_y      (pix_y),
    .pix_data   (pix_data),
    
    // Dynamic parameters from SPI receiver
    .param_phase  (param_phase),
    .param_kx     (param_kx),
    .param_k1z    (param_k1z),
    .param_k2z    (param_k2z),
    .param_E_inc  (param_E_inc),
    .param_E_ref  (param_E_ref),
    .param_E_tra  (param_E_tra),
    .param_alpha  (param_alpha),
    .param_is_TIR (param_is_TIR)
);
    
endmodule