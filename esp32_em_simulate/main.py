from machine import Pin, SPI, I2C, disable_irq, enable_irq
from micropython import const
import math
import time


# Pin assignments. Adjust these constants if your wiring differs.
ENCODER_A_PIN = const(32)
ENCODER_B_PIN = const(33)
ENCODER_BTN_PIN = const(25)

OLED_I2C_ID = const(0)
OLED_SCL_PIN = const(22)
OLED_SDA_PIN = const(21)
OLED_WIDTH = const(128)
OLED_HEIGHT = const(64)
OLED_ADDR = const(0x78)
DEBUG_SERIAL = const(1)

SPI_ID = const(2)
SPI_SCLK_PIN = const(14)
SPI_MOSI_PIN = const(13)
SPI_CS_PIN = const(27)
SPI_BAUDRATE = const(2_000_000)

PAYLOAD_BYTES = const(32)
FIXED_SCALE = const(1)  # FPGA expects plain integers, not Q8.8 fixed point.
FRAME_INTERVAL_MS = const(16)
DEBOUNCE_MS = const(2)
BUTTON_DEBOUNCE_MS = const(180)
DEBUG_INTERVAL_MS = const(1000)
PHASE_RATE_PER_SECOND = const(1024) # 1 full wave is 256. 1024 means 4 waves per second.

PARAM_THETA = const(0)
PARAM_N1 = const(1)
PARAM_N2 = const(2)
PARAM_COUNT = const(3)

K0 = 10.0
E_INC = 120.0

PARAM_NAMES = ("theta", "n1", "n2")
PARAM_DESCRIPTIONS = ("Angle", "Medium 1", "Medium 2")


class RotaryEncoder:
    _TRANSITIONS = (0, 1, -1, 0, -1, 0, 0, 1, 1, 0, 0, -1, 0, -1, 1, 0)

    def __init__(self, pin_a, pin_b):
        self.pin_a = Pin(pin_a, Pin.IN, Pin.PULL_UP)
        self.pin_b = Pin(pin_b, Pin.IN, Pin.PULL_UP)
        self._state = (self.pin_a.value() << 1) | self.pin_b.value()
        self._accum = 0
        self._steps = 0
        self._last_ms = time.ticks_ms()
        self.pin_a.irq(trigger=Pin.IRQ_RISING | Pin.IRQ_FALLING, handler=self._handle_irq)
        self.pin_b.irq(trigger=Pin.IRQ_RISING | Pin.IRQ_FALLING, handler=self._handle_irq)

    def _handle_irq(self, _pin):
        now = time.ticks_ms()
        if time.ticks_diff(now, self._last_ms) < DEBOUNCE_MS:
            return
        self._last_ms = now

        new_state = (self.pin_a.value() << 1) | self.pin_b.value()
        key = (self._state << 2) | new_state
        self._state = new_state

        delta = self._TRANSITIONS[key]
        if delta == 0:
            return

        self._accum += delta
        if self._accum >= 4:
            self._steps += 1
            self._accum = 0
        elif self._accum <= -4:
            self._steps -= 1
            self._accum = 0

    def read(self):
        irq_state = disable_irq()
        steps = self._steps
        self._steps = 0
        enable_irq(irq_state)
        return steps


def clamp(value, low, high):
    return min(max(value, low), high)


def to_u16_q8_8(value):
    fixed = int(round(value * FIXED_SCALE))
    return clamp(fixed, 0, 0xFFFF)


def put_u16(buffer, offset, value):
    value &= 0xFFFF
    buffer[offset] = (value >> 8) & 0xFF
    buffer[offset + 1] = value & 0xFF


def put_u32(buffer, offset, value):
    value &= 0xFFFFFFFF
    buffer[offset] = (value >> 24) & 0xFF
    buffer[offset + 1] = (value >> 16) & 0xFF
    buffer[offset + 2] = (value >> 8) & 0xFF
    buffer[offset + 3] = value & 0xFF


def calculate_fields(theta_deg, n1, n2):
    theta_rad = theta_deg * math.pi / 180.0
    k1 = K0 * n1
    k2 = K0 * n2

    kx = k1 * math.sin(theta_rad)
    k1z = k1 * math.cos(theta_rad)

    if kx > k2:
        alpha = math.sqrt((kx * kx) - (k2 * k2))
        return {
            "kx": kx,
            "k1z": k1z,
            "k2z": 0.0,
            "e_inc": E_INC,
            "e_ref": E_INC,
            "e_tra": E_INC,
            "alpha": alpha,
            "is_tir": 1,
        }

    k2z = math.sqrt((k2 * k2) - (kx * kx))
    denominator = k1z + k2z
    r = 0.0 if denominator == 0 else (k1z - k2z) / denominator
    t = 1.0 + r

    return {
        "kx": kx,
        "k1z": k1z,
        "k2z": k2z,
        "e_inc": E_INC,
        "e_ref": E_INC * abs(r),
        "e_tra": E_INC * t,
        "alpha": 0.0,
        "is_tir": 0,
    }


def build_payload(fields, phase_counter):
    payload = bytearray(PAYLOAD_BYTES)
    put_u32(payload, 0, phase_counter)
    put_u16(payload, 4, to_u16_q8_8(fields["kx"]))
    put_u16(payload, 6, to_u16_q8_8(fields["k1z"]))
    put_u16(payload, 8, to_u16_q8_8(fields["k2z"]))
    put_u16(payload, 10, to_u16_q8_8(fields["e_inc"]))
    put_u16(payload, 12, to_u16_q8_8(fields["e_ref"]))
    put_u16(payload, 14, to_u16_q8_8(fields["e_tra"]))
    put_u16(payload, 16, to_u16_q8_8(fields["alpha"]))
    put_u16(payload, 18, fields["is_tir"])
    return payload


def send_to_fpga(spi, cs, payload):
    cs.value(0)
    spi.write(payload)
    cs.value(1)


def oled_addr_candidates(configured_addr, scanned_devices):
    candidates = []

    for addr in scanned_devices:
        candidates.append(addr)

    # Some OLED modules document the 8-bit write address 0x78.
    # MicroPython I2C uses the 7-bit address, so 0x78 becomes 0x3C.
    if configured_addr in (0x78, 0x7A):
        candidates.append(configured_addr >> 1)

    candidates.append(configured_addr)
    candidates.append(0x3C)
    candidates.append(0x3D)

    unique = []
    for addr in candidates:
        if 0x08 <= addr <= 0x77 and addr not in unique:
            unique.append(addr)
    return unique


def init_oled():
    try:
        from ssd1306 import SSD1306_I2C

        i2c = I2C(
            OLED_I2C_ID,
            scl=Pin(OLED_SCL_PIN),
            sda=Pin(OLED_SDA_PIN),
            freq=400_000,
        )
        devices = i2c.scan()
        last_error = None
        for addr in oled_addr_candidates(OLED_ADDR, devices):
            try:
                oled = SSD1306_I2C(OLED_WIDTH, OLED_HEIGHT, i2c, addr=addr)
                oled.fill(0)
                oled.text("OLED ready", 0, 0)
                oled.text("I2C: 0x%02X" % addr, 0, 16)
                oled.show()
                if DEBUG_SERIAL:
                    print("OLED ready at 0x%02X, scan=%s" % (addr, devices))
                return oled
            except Exception as error:
                last_error = error

        if DEBUG_SERIAL:
            print("OLED init failed: %s, scan=%s" % (last_error, devices))
    except Exception as error:
        if DEBUG_SERIAL:
            print("OLED init failed: %s" % error)
        return None


def selected_value_text(selected, theta_deg, n1, n2):
    if selected == PARAM_THETA:
        return "Value: %2.0f deg" % theta_deg
    if selected == PARAM_N1:
        return "Value: %.2f" % n1
    return "Value: %.2f" % n2


def update_oled(oled, selected, theta_deg, n1, n2):
    if oled is None:
        return

    oled.fill(0)
    oled.text("Adjusting anim", 0, 0)
    oled.text("Param: %s" % PARAM_NAMES[selected], 0, 16)
    oled.text(PARAM_DESCRIPTIONS[selected], 0, 28)
    oled.text(selected_value_text(selected, theta_deg, n1, n2), 0, 44)
    oled.text("T:%02.0f n1:%.2f" % (theta_deg, n1), 0, 56)
    oled.show()


def print_debug(fields, phase_counter, payload):
    byte_text = ""
    for value in payload[:20]:
        if byte_text:
            byte_text += " "
        byte_text += "%02X" % value

    print(
        "TX phase=%d kx=%.2f k1z=%.2f k2z=%.2f Eref=%.2f Etra=%.2f TIR=%d bytes=%s"
        % (
            phase_counter,
            fields["kx"],
            fields["k1z"],
            fields["k2z"],
            fields["e_ref"],
            fields["e_tra"],
            fields["is_tir"],
            byte_text,
        )
    )


def update_selected_param(selected, steps, theta_deg, n1, n2):
    if steps == 0:
        return theta_deg, n1, n2

    if selected == PARAM_THETA:
        theta_deg = clamp(theta_deg + steps, 0.0, 89.0)
    elif selected == PARAM_N1:
        n1 = clamp(n1 + (steps * 0.01), 0.10, 4.00)
    else:
        n2 = clamp(n2 + (steps * 0.01), 0.10, 4.00)

    return theta_deg, n1, n2


def main():
    encoder = RotaryEncoder(ENCODER_A_PIN, ENCODER_B_PIN)
    button = Pin(ENCODER_BTN_PIN, Pin.IN, Pin.PULL_UP)
    oled = init_oled()
    cs = Pin(SPI_CS_PIN, Pin.OUT, value=1)
    spi = SPI(
        SPI_ID,
        baudrate=SPI_BAUDRATE,
        polarity=0,
        phase=0,
        bits=8,
        firstbit=SPI.MSB,
        sck=Pin(SPI_SCLK_PIN),
        mosi=Pin(SPI_MOSI_PIN),
    )

    theta_deg = 30.0
    n1 = 1.00
    n2 = 1.50
    selected = PARAM_THETA
    phase_counter = 0
    last_button_ms = time.ticks_ms()
    last_frame_ms = time.ticks_ms()
    last_debug_ms = time.ticks_ms()
    update_oled(oled, selected, theta_deg, n1, n2)

    while True:
        steps = encoder.read()
        theta_deg, n1, n2 = update_selected_param(selected, steps, theta_deg, n1, n2)
        display_changed = steps != 0

        now = time.ticks_ms()
        if button.value() == 0 and time.ticks_diff(now, last_button_ms) > BUTTON_DEBOUNCE_MS:
            selected = (selected + 1) % PARAM_COUNT
            last_button_ms = now
            display_changed = True

        if display_changed:
            update_oled(oled, selected, theta_deg, n1, n2)

        elapsed_ms = time.ticks_diff(now, last_frame_ms)
        if elapsed_ms >= FRAME_INTERVAL_MS:
            phase_counter = (phase_counter + ((PHASE_RATE_PER_SECOND * elapsed_ms) // 1000)) & 0xFFFFFFFF
            fields = calculate_fields(theta_deg, n1, n2)
            payload = build_payload(fields, phase_counter)
            send_to_fpga(spi, cs, payload)
            if DEBUG_SERIAL and time.ticks_diff(now, last_debug_ms) >= DEBUG_INTERVAL_MS:
                last_debug_ms = now
                try:
                    print_debug(fields, phase_counter, payload)
                except Exception as error:
                    print("debug print failed: %s" % error)
            last_frame_ms = now

        time.sleep_ms(1)


main()
