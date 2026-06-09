param(
    [string]$Port = "COM7"
)

# 上傳當前資料夾的主要檔案到 ESP32 (需安裝 mpremote)
# 使用範例: .\upload_to_esp32.ps1 -Port COM7

Write-Host "Uploading files to $Port..."

# 上傳指定檔案
mpremote connect $Port fs put main.py
mpremote connect $Port fs put ssd1306.py

# 或一次上傳整個資料夾（視 mpremote 版本支援）
# mpremote connect $Port fs put .

Write-Host "Upload finished. Restart the board if needed."
