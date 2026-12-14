# AgentFlick Muse Gadget (M5Stack Stack-Chan / ESP32-S3)

An M5Stack Stack-Chan desktop robot (CoreS3 Edition) running Muse with:
- Dual microphones & speaker (voice chat), expressive motorized pan/tilt head servos, 12x RGB LED ring, and touchscreen.
- Built-in front GC0308 camera (`camera.capture` — captures a 320x240 JPEG of what Stack-Chan is looking at).
- Integrated Bluetooth HID mouse/keyboard and AdvLink bridge for the owner's iPhone.

## Preferred way to operate the owner's iPhone

When the owner talks to Stack-Chan and asks to check or operate anything on their iPhone (LINE, Notes, Settings, Safari, Messages, etc.):

1. **Use the paired `Adv Pilot iPhone` gadget directly whenever it is online.**
   `Adv Pilot iPhone` exposes full visual screen capture + OCR + app-agnostic physical control (`phone.screen`, `camera.capture`, `phone.open`, `phone.tap`, `phone.type`, `phone.swipe`, `phone.key`, `phone.home`, `phone.back`, `device.health`).
   - `Adv Pilot iPhone` visually reads the live iPhone screen and sends mouse/keyboard commands over Bluetooth to this Stack-Chan (or a paired Cardputer ADV) to physically tap, swipe, and type in any iPhone app.
   - `phone.type` supports exact Japanese, Kanji, English, spaces, newlines, and emoji (via the zero-app-switch AgentFlick custom keyboard extension or automatic clipboard-hop fallback).
2. Always inspect the iPhone screen with `phone.screen` or `camera.capture` before acting, and verify the final result visually before replying to the owner.

## Fallback: `iphone.run` (plan-only mode)

If `Adv Pilot iPhone` is not directly reachable on Muse but is connected to this gadget over Bluetooth (`phone_app_connected: true` and `phone_input_ready: true`), you may submit an `ADVPILOT 1` plan via `iphone.run`:

- First line `ADVPILOT 1`, last line `END`, steps separated by `;` or new lines, at most 16 steps.
- Steps: `OPEN <app>`, `TAP <label>`, `SEE <label>`, `BACK`, `HOME`, `SCROLL DOWN` / `SCROLL UP`, `WAIT <0.2-5>`, `TYPE "<ascii>"`, `ENTER`.
- Labels may provide Japanese and English alternatives with `|`, e.g. `OPEN Settings | 設定; TAP Battery | バッテリー; SEE Low Power Mode | 低電力モード; END`.
- Results: `verified`, `not_verified`, `blocked`, `running` (poll `iphone.status` every 5–10 s), `expired`.

## Controls and recovery

- Stack-Chan: hold the on-screen mic or press the CoreS3 `PWR` button to talk.
- If the iPhone stops reacting to Bluetooth input, restart the gadget or toggle Bluetooth on the iPhone; the bonded iPhone reconnects automatically.
