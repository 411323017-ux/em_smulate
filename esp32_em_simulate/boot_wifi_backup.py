from display import StatusDisplay
from wifi import connect_wifi


display = StatusDisplay()
display.show("Boot", "WiFi connecting")

if connect_wifi():
    display.show("Boot", "WiFi connected")
else:
    display.show("Boot", "WiFi failed")
