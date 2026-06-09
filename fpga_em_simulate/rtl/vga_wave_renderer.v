module vga_wave_renderer
(
    // 基礎 VGA 訊號
    input   wire            vga_clk,
    input   wire            sys_rst_n,
    input   wire    [9:0]   pix_x,      // 0~639
    input   wire    [9:0]   pix_y,      // 0~479
    output  reg     [15:0]  pix_data,   // RGB565 輸出
    
    // 物理係數 (來自影子暫存器或 Hardcoded)
    input   wire    [31:0]  param_phase,
    input   wire    [15:0]  param_kx,   
    input   wire    [15:0]  param_k1z,  
    input   wire    [15:0]  param_k2z,  
    input   wire    [15:0]  param_E_inc,
    input   wire    [15:0]  param_E_ref,
    input   wire    [15:0]  param_E_tra,
    input   wire    [15:0]  param_alpha,
    input   wire            param_is_TIR
);

    // --- Stage 1: Phase and Decay Address Calculation ---
    reg [9:0]  stg1_pix_y;
    reg [15:0] stg1_phase_inc; // 新增：入射波相位
    reg [15:0] stg1_phase_ref; // 新增：反射波相位
    reg [15:0] stg1_phase_tra; // 新增：透射波相位
    reg [15:0] stg1_decay_addr;

    always @(posedge vga_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            stg1_pix_y <= 10'd0;
            stg1_phase_inc <= 16'd0;
            stg1_phase_ref <= 16'd0;
            stg1_phase_tra <= 16'd0;
            stg1_decay_addr <= 16'd0;
        end else begin
            stg1_pix_y <= pix_y;
            
            if (pix_y < 10'd240) begin
                // Region 1 (Upper half): 計算兩道波的獨立相位
                // 入射波：朝著 +z (向下) 前進
                stg1_phase_inc <= param_phase - (param_kx * pix_x) - (param_k1z * (10'd240 - pix_y));
                // 反射波：朝著 -z (向上) 前進 (注意這裡是 + 號)
                stg1_phase_ref <= param_phase - (param_kx * pix_x) + (param_k1z * (10'd240 - pix_y));
                
                stg1_decay_addr <= 16'd0;
            end else begin
                // Region 2 (Lower half): 透射波相位
                stg1_phase_tra <= param_phase - (param_kx * pix_x) - (param_k2z * (pix_y - 10'd240));
                
                if (param_is_TIR) begin
                    stg1_decay_addr <= param_alpha * (pix_y - 10'd240);
                end else begin
                    stg1_decay_addr <= 16'd0;
                end
            end
        end
    end

    // --- Stage 2: ROM Lookup ---
    wire [7:0] cos_val_inc; // 入射波或透射波的 cos 值
    wire [7:0] cos_val_ref; // 反射波的 cos 值
    wire [7:0] exp_val_out;
    reg  [9:0] stg2_pix_y;

    wire [7:0] final_decay_addr = (stg1_decay_addr > 16'd255) ? 8'd255 : stg1_decay_addr[7:0];

    // ROM 1: 負責查入射波 (上半部) 或透射波 (下半部)
    cos_rom u_cos_rom_1 (
        .clk (vga_clk),
        .addr( (stg1_pix_y < 10'd240) ? stg1_phase_inc[7:0] : stg1_phase_tra[7:0] ),
        .data(cos_val_inc)
    );

    // ROM 2: 專門負責查反射波 (上半部)
    cos_rom u_cos_rom_2 (
        .clk (vga_clk),
        .addr(stg1_phase_ref[7:0]),
        .data(cos_val_ref)
    );

    exp_rom u_exp_rom (
        .clk (vga_clk),
        .addr(final_decay_addr),
        .data(exp_val_out)
    );

    always @(posedge vga_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            stg2_pix_y <= 10'd0;
        end else begin
            stg2_pix_y <= stg1_pix_y;
        end
    end

    // --- Stage 3: Amplitude Scaling (DSP) ---
    reg signed [15:0] stg3_y_amplitude;

    wire signed [15:0] signed_cos_inc = $signed(cos_val_inc);
    wire signed [15:0] signed_cos_ref = $signed(cos_val_ref);
    wire signed [15:0] signed_E_inc   = $signed(param_E_inc);
    wire signed [15:0] signed_E_ref   = $signed(param_E_ref);
    wire signed [15:0] signed_E_tra   = $signed(param_E_tra);

    always @(posedge vga_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            stg3_y_amplitude <= 16'd0;
        end else begin
            if (stg2_pix_y < 10'd240) begin
                // Region 1: 物理干涉疊加 (入射波 + 反射波)
                // 這樣寫才能產生空間中波峰波谷交錯的「駐波」現象
                stg3_y_amplitude <= (signed_cos_inc * signed_E_inc) + (signed_cos_ref * signed_E_ref);
            end else begin
                // Region 2: 透射波 (與原本邏輯相同，只是變數換成 signed_cos_inc)
                if (param_is_TIR) begin
                    stg3_y_amplitude <= (signed_cos_inc * $signed({1'b0, exp_val_out}) * signed_E_tra) >>> 8;
                end else begin
                    stg3_y_amplitude <= signed_cos_inc * signed_E_tra;
                end
            end
        end
    end

    // --- Stage 4: Color Mapping ---
    always @(posedge vga_clk or negedge sys_rst_n) begin : color_mapping
        integer temp_val;
        reg [4:0] r_out;
        reg [5:0] g_out;
        reg [4:0] b_out;

        if (!sys_rst_n) begin
            pix_data <= 16'h0000; // Black
        end else begin
            temp_val = (stg3_y_amplitude >>> 7) + 128; // Div 128 -> range -205 to 205.
            if (temp_val > 255) temp_val = 255;
            if (temp_val < 0) temp_val = 0;
            
            // Jet Colormap Approximation (RGB565)
            if (temp_val < 32) begin
                r_out = 0;
                g_out = 0;
                b_out = 16 + (temp_val >> 1);
            end else if (temp_val < 96) begin
                r_out = 0;
                g_out = temp_val - 32;
                b_out = 31;
            end else if (temp_val < 128) begin
                r_out = 0;
                g_out = 63;
                b_out = 31 - (temp_val - 96);
            end else if (temp_val < 160) begin
                r_out = temp_val - 128;
                g_out = 63;
                b_out = 0;
            end else if (temp_val < 224) begin
                r_out = 31;
                g_out = 63 - (temp_val - 160);
                b_out = 0;
            end else begin
                r_out = 31 - ((temp_val - 224) >> 1);
                g_out = 0;
                b_out = 0;
            end
            
            pix_data <= {r_out, g_out, b_out};
        end
    end

endmodule
