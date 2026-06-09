# ESP32 MicroPython 控制端

這個資料夾放的是 ESP32 端的程式，負責當作整個電磁波模擬系統的控制器。

## 功能

- 讀取旋轉編碼器，調整 `theta`、`n1`、`n2`
- 用按鈕切換目前正在編輯的參數
- 在 OLED 上顯示當前數值
- 計算電磁波相關參數
- 透過 SPI 把 32 bytes 的資料送到 FPGA

## 主要檔案

- `main.py`：主程式
- `boot.py`：開機後直接啟動主程式，不進行 Wi-Fi 初始化
- `boot_wifi_backup.py`：備份版本的 boot 程式
- `ssd1306.py`：OLED 驅動
- `upload_to_esp32.ps1`：上傳到 ESP32 的 PowerShell 腳本

## 執行流程

1. ESP32 開機後執行 `main.py`
2. 旋轉編碼器改變參數數值
3. OLED 顯示目前正在調整的參數
4. 每一幀將計算結果打包後送到 FPGA

## 傳輸格式

SPI 封包固定 32 bytes，內容包含：

- `phase_counter`
- `kx`
- `k1z`
- `k2z`
- `E_inc`
- `E_ref`
- `E_tra`
- `alpha`
- `is_TIR`

## 備註

- 腳位定義都在 `main.py` 開頭，接線不同時直接改常數即可。
- 如果只想快速理解 ESP32 端，先看 `main.py` 就夠了。
