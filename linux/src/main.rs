//! Keyswap for Linux — thin X11/Wayland shell powered by `keyswap_core`.
//!
//! Planned Linux integration:
//! - X11: `XRecord` / `evdev` for key capture + `XTest` / `uinput` for injection + XKB group switch
//! - Wayland: `evdev` + `uinput` daemon (or IBus / Fcitx5 engine plugin)
//! - System tray: StatusNotifierItem (`ksni` crate)

use keyswap_core::{detect, text, KsMode, KsState};

fn main() {
    let mut state = KsState::default();

    #[cfg(target_os = "linux")]
    {
        run_linux(&mut state);
    }

    #[cfg(not(target_os = "linux"))]
    {
        run_smoke_check(&mut state);
    }
}

#[cfg(target_os = "linux")]
fn run_linux(state: &mut KsState) {
    println!("Keyswap for Linux (core ready, layout={:?})", state.layout);
    println!("Linux evdev/uinput or X11/IBus integration goes here.");
}

#[cfg(not(target_os = "linux"))]
fn run_smoke_check(state: &mut KsState) {
    // Verify core integration even when compiled on macOS/Windows.
    let sample = "l;ylfu";
    if let Some((converted, dir)) = detect::suggest_auto_correct(sample, state.layout, &state.lists)
    {
        let diff = text::compute_diff(sample, &converted);
        state.buffer.record_auto_correct(sample.into(), converted.clone(), dir);
        println!(
            "keyswap-linux (non-Linux build): '{}' -> '{}' (dir={:?}, delete={}, insert='{}')",
            sample, converted, dir, diff.delete_chars, diff.insert
        );
    } else {
        let _ = KsMode::Off;
    }
}
