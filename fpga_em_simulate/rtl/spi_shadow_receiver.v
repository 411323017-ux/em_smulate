module spi_shadow_receiver
(
    input  wire         clk,        // FPGA 內部高速時脈 (例如 50MHz)
    input  wire         rst_n,      // 系統重置
    
    // SPI 實體接腳 (來自 MCU)
    input  wire         spi_cs,     // Chip Select (低電位有效)
    input  wire         spi_sclk,   // SPI Clock
    input  wire         spi_mosi,   // Master Out Slave In
    
    // 與 VGA 模組的同步訊號
    input  wire         vga_vsync,  // 垂直同步訊號 (從 VGA 控制器拉過來)
    
    // 輸出到渲染管線的穩定參數 (影子暫存器)
    output reg  [31:0]  param_phase,
    output reg  [15:0]  param_kx,
    output reg  [15:0]  param_k1z,
    output reg  [15:0]  param_k2z,
    output reg  [15:0]  param_E_inc,
    output reg  [15:0]  param_E_ref,
    output reg  [15:0]  param_E_tra,
    output reg  [15:0]  param_alpha,
    output reg          param_is_TIR
);

    // --- 1. 消除亞穩態與邊緣偵測 ---
    reg [2:0] cs_r;
    reg [2:0] sclk_r;
    reg [1:0] mosi_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cs_r   <= 3'b111;
            sclk_r <= 3'b000;
            mosi_r <= 2'b00;
        end else begin
            cs_r   <= {cs_r[1:0], spi_cs};
            sclk_r <= {sclk_r[1:0], spi_sclk};
            mosi_r <= {mosi_r[0], spi_mosi};
        end
    end

    // 邊緣偵測邏輯
    // 假設 SPI 模式為 CPOL=0, CPHA=0 (SCLK 閒置為 0，在上升沿取樣資料)
    wire sclk_rising = (sclk_r[2:1] == 2'b01); 
    wire cs_falling  = (cs_r[2:1]   == 2'b10); // CS 拉低代表通訊開始
    wire cs_rising   = (cs_r[2:1]   == 2'b01); // CS 拉高代表一幀資料傳輸結束

    // 穩定取樣後的 MOSI
    wire mosi_data   = mosi_r[1];

    // --- 2. 接收緩衝區 (Receive Buffer) ---
    // 定義 256-bit 的接收緩衝區 (第一空間)
    reg [255:0] rx_buffer;
    
    // 追蹤收到了幾個 bit
    reg [8:0] bit_cnt; 

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_buffer <= 256'd0;
            bit_cnt   <= 9'd0;
        end else if (cs_falling) begin
            // 每次 CS 拉低，準備開始接收新封包，重置計數器
            bit_cnt   <= 9'd0; 
        end else if (~cs_r[1] && sclk_rising) begin
            // 當 CS 為低電位，且 SCLK 發生上升沿時，將資料推入
            // MSB First: 舊資料往左移，新資料放最右邊 (LSB)
            rx_buffer <= {rx_buffer[254:0], mosi_data};
            bit_cnt   <= bit_cnt + 1'b1;
        end
    end

    // --- 3. 影子暫存器更新邏輯 ---
    reg data_ready;
    reg [2:0] vsync_r;

    // 偵測 VSYNC 下降沿
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            vsync_r <= 3'b000;
        end else begin
            vsync_r <= {vsync_r[1:0], vga_vsync};
        end
    end
    wire vsync_falling = (vsync_r[2:1] == 2'b10);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_ready <= 1'b0;
            param_phase  <= 32'd0;
            param_kx     <= 16'd8;         // 預設為之前的 hardcoded 值
            param_k1z    <= 16'd12;
            param_k2z    <= 16'd18;
            param_E_inc  <= 16'd120;
            param_E_ref  <= 16'd60;
            param_E_tra  <= 16'd100;
            param_alpha  <= 16'd0;
            param_is_TIR <= 1'b0;
        end else begin
            // 條件一：MCU 傳輸完成 (256 bits = 32 Bytes)
            if (cs_rising && bit_cnt == 9'd256) begin
                data_ready <= 1'b1; // 標記有新資料可以更新
            end
            
            // 條件二：VGA 進入消隱區，且有新資料
            if (vsync_falling && data_ready) begin
                // 把 256-bit 的大封包切塊，塞進各個物理參數
                param_phase  <= rx_buffer[255:224]; // Byte 0-3
                param_kx     <= rx_buffer[223:208]; // Byte 4-5
                param_k1z    <= rx_buffer[207:192]; // Byte 6-7
                param_k2z    <= rx_buffer[191:176]; // Byte 8-9
                param_E_inc  <= rx_buffer[175:160]; // Byte 10-11
                param_E_ref  <= rx_buffer[159:144]; // Byte 12-13
                param_E_tra  <= rx_buffer[143:128]; // Byte 14-15
                param_alpha  <= rx_buffer[127:112]; // Byte 16-17
                param_is_TIR <= rx_buffer[96];      // Byte 18-19 (LSB bit)
                
                data_ready <= 1'b0; // 更新完畢，放下旗標等待下一包
            end
        end
    end
endmodule
