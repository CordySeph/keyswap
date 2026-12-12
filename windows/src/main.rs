//! Keyswap for Windows — thin Win32 shell powered by `keyswap_core`.
//!
//! Planned Win32 integration:
//! - Global keyboard hook: `SetWindowsHookExW(WH_KEYBOARD_LL, ...)`
//! - Synthetic typing: `SendInput` with `KEYEVENTF_UNICODE` + `VK_BACK`
//! - Layout switch: `PostMessageW(GetForegroundWindow(), WM_INPUTLANGCHANGEREQUEST, ...)`
//! - System tray icon: `Shell_NotifyIconW` (or `tray-icon` crate)

use keyswap_core::{detect, text, KsMode, KsState};

fn main() {
    let mut state = KsState::default();

    #[cfg(target_os = "windows")]
    {
        run_windows(&mut state);
    }

    #[cfg(not(target_os = "windows"))]
    {
        run_smoke_check(&mut state);
    }
}

#[cfg(target_os = "windows")]
fn run_windows(state: &mut KsState) {
    println!("Keyswap for Windows (core ready, layout={:?})", state.layout);
    println!("Win32 WH_KEYBOARD_LL hook + SendInput integration goes here.");
}

#[cfg(not(target_os = "windows"))]
fn run_smoke_check(state: &mut KsState) {
    // Verify core integration even when compiled on macOS/Linux.
    let sample = "l;ylfu";
    if let Some((converted, dir)) = detect::suggest_auto_correct(sample, state.layout, &state.lists)
    {
        let diff = text::compute_diff(sample, &converted);
        state.buffer.record_auto_correct(sample.into(), converted.clone(), dir);
        println!(
            "keyswap-windows (non-Windows build): '{}' -> '{}' (dir={:?}, delete={}, insert='{}')",
            sample, converted, dir, diff.delete_chars, diff.insert
        );
    } else {
        let _ = KsMode::Off;
    }
}
