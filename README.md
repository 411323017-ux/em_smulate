# em_smulate

這個專案是一個「ESP32 + FPGA」的電磁波介面模擬系統。

ESP32 端負責讓使用者用旋轉編碼器即時調整參數，並把計算好的模擬數值透過 SPI 傳給 FPGA；FPGA 端再根據接收到的參數去更新畫面與模擬結果。整體流程是把「可調參數、即時計算、畫面顯示、硬體傳輸」串成一個完整的互動展示。

## 專案內容

- `esp32_em_simulate/`
  - ESP32 MicroPython 程式
  - 使用旋轉編碼器切換/調整參數
  - OLED 顯示目前調整中的數值
  - 透過 SPI 將資料送到 FPGA

- `fpga_em_simulate/`
  - FPGA Verilog 原始碼
  - SPI 接收模組
  - VGA 輸出控制
  - 模擬與 Quartus 專案檔

## ESP32 端在做什麼

ESP32 的 `main.py` 會做三件事：

1. 讀取旋轉編碼器與按鈕。
2. 根據目前設定的角度 `theta`、介質參數 `n1` / `n2` 計算電磁波相關數值。
3. 每一幀把資料打包成 32 bytes 的 SPI payload，送給 FPGA。

傳送的內容包含：

- `phase_counter`
- `kx`
- `k1z`
- `k2z`
- `E_inc`
- `E_ref`
- `E_tra`
- `alpha`
- `is_TIR`

OLED 會同步顯示目前正在調整的參數與數值，方便操作時直接確認結果。

## FPGA 端在做什麼

FPGA 端的重點是接收 ESP32 傳來的 SPI 資料，並在 VGA 畫面更新時使用這些參數。

主要功能包括：

- `spi_shadow_receiver.v`
  - 接收 ESP32 的 32-byte SPI 封包
  - 把資料暫存起來，等到 `vsync` 再更新成有效參數

- `vga_ctrl.v`
  - 產生 VGA 同步訊號
  - 提供像素座標與 RGB 輸出時序

- `vga_colorbar.v` / `vga_wave_renderer.v`
  - 根據參數繪製畫面內容

## 資料封包格式

ESP32 送出的 SPI 封包固定為 32 bytes，使用大端序排列：

| Byte | 內容 |
| --- | --- |
| 0-3 | `phase_counter` |
| 4-5 | `kx` |
| 6-7 | `k1z` |
| 8-9 | `k2z` |
| 10-11 | `E_inc` |
| 12-13 | `E_ref` |
| 14-15 | `E_tra` |
| 16-17 | `alpha` |
| 18-19 | `is_TIR` |

## 執行方式

### ESP32

1. 將 `esp32_em_simulate/main.py`、`boot.py`、`ssd1306.py` 等檔案燒錄到 ESP32 的 MicroPython 環境。
2. 接好旋轉編碼器、OLED 與 SPI 腳位。
3. 開機後就會直接進入主程式，不做 Wi-Fi 啟動。

### FPGA

1. 用 Quartus 開啟 `fpga_em_simulate/quartus_project/`。
2. 編譯後把 `.sof` 燒錄到 FPGA 板子。
3. 透過 SPI 連上 ESP32，就能看到即時更新的模擬畫面。

## 備註

- 這個專案偏硬體整合，實際腳位需要依照你的板子接線調整。
- `esp32_em_simulate/main.py` 裡已經把常用參數整理成常數，修改起來會比較直接。
- 如果你只想看 ESP32 端邏輯，先讀 `main.py` 和 `4.esp32_plan.md` 就很夠了。
