# Keyswap

A lightweight, open-source macOS menu bar app that fixes text typed on the wrong keyboard layout (**English ↔ Thai**) and translates selected text on the fly.

แอป macOS ขนาดเบาบน menu bar สำหรับแก้ข้อความที่ลืมเปลี่ยนภาษา (**อังกฤษ ↔ ไทย**) อัตโนมัติ พร้อมฟีเจอร์แปลภาษาในตัว

---

## Features / ฟีเจอร์หลัก

- **Auto-correct while typing** — Detects mistyped Thai/English words when you press `Space`, fixes them automatically, and switches your keyboard layout.
- **Instant undo & learning** — Press `Shift + Backspace` right after an auto-correction to revert it and automatically add the word to `never.txt`.
- **Manual fix** — Press `Shift + Backspace` to fix what you just typed, or `Ctrl + Shift + Space` to convert selected text.
- **Built-in Translator (`Ctrl + Shift + T`)** — Select any text and press `Ctrl + Shift + T` for a floating translation popup with **Copy**, **Replace**, and a **target language picker** (Auto TH↔EN, EN, TH, JA, ZH, KO, FR, DE, ES, VI):
  - Uses **Apple Translation** (offline, private, free) by default.
  - Optionally switch to any **OpenAI-compatible External API** via *Menu → Settings… → Translation*.
- **Excluded Apps** — Pause auto-correct automatically in coding/terminal apps (Terminal, iTerm2, VS Code, Warp by default; customizable in *Settings…*).
- **Native Settings Window (`⌘,`)** — Configure auto-correct, excluded apps, sound alerts, and translation engine/API in one place.
- **Multiple layouts** — Supports Kedmanee, Pattachote, ABC, US, Dvorak, and other installed macOS keyboard layouts.
- **Custom word lists** — Edit `always.txt` and `never.txt` via *Menu → Open word lists…*.
- **Privacy-first** — Runs 100% locally. No keystrokes are ever logged or sent anywhere (unless you explicitly choose an External API for translation).

---

## Shortcuts / ปุ่มลัด

| Shortcut | Action |
|---|---|
| `Shift + Backspace` | Fix the text you just typed (or undo the last auto-correction) |
| `Ctrl + Shift + Space` | Convert the selected text (EN ↔ TH) |
| `Ctrl + Shift + T` | Translate the selected text (popup with Copy / Replace) |
| `Ctrl + Option + Space` | Toggle Auto-correct on / off |

---

## Install / วิธีติดตั้ง

### Download `.dmg` (Apple Silicon)
1. Download `Keyswap.dmg` from [Releases](https://github.com/CordySeph/keyswap/releases).
2. Open `Keyswap.dmg` and drag **Keyswap** into **Applications**.
3. Since this build is not yet Apple-notarized, run this once in Terminal to allow macOS to open it:
   ```bash
   xattr -cr /Applications/Keyswap.app
   ```
4. Open **Keyswap** from Applications and grant Accessibility permission (see below).

### Build from Source / วิธี Build เอง

Requires **macOS 15+** (for Apple Translation), **Rust (`cargo`)**, and **Xcode Command Line Tools (`swiftc`)**.

```bash
git clone https://github.com/CordySeph/keyswap.git
cd keyswap
./build.sh
open build/Keyswap.app
```

### Accessibility Permission / การให้สิทธิ์ Accessibility

1. Click the Keyswap icon in the menu bar → **Accessibility: Not granted — click to fix**.
2. Enable **Keyswap** in **System Settings → Privacy & Security → Accessibility**.
3. Keyswap detects the permission automatically within 2 seconds — no relaunch needed.

> **Tip for developers:** Create a self-signed Code Signing certificate named `Keyswap Dev` in your login keychain (or pass `SIGN_IDENTITY="Your Cert" ./build.sh`) so macOS preserves your Accessibility grant across rebuilds.

---

## Report a Bug / แจ้งปัญหา

Click **Keyswap menu bar icon → Report a Bug…** to open a pre-filled GitHub Issue, or open one directly at:
https://github.com/CordySeph/keyswap/issues

---

## Support / สนับสนุนผู้พัฒนา

If Keyswap saves you time, you can support its development via **Thai QR (PromptPay)** or **Crypto**:

<p>
  <img src="assets/donate-qr.jpg" alt="Donate via PromptPay QR" width="240" />
</p>

- **ETH (ERC-20):** `0x077A974dE5bF89B98d9E6031e20C1AeFfe73e3D5`
- **BNB (BEP-20):** `0x077A974dE5bF89B98d9E6031e20C1AeFfe73e3D5`
- **BTC:** `bc1qg5z9z9cmuye7e8ls7qqc7szurecwxm6xqlg9mk`

---

## License

MIT License — see [LICENSE](LICENSE).
