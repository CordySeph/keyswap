//! keyswap core: state machine + EN<->TH (Kedmanee) key mapping, exposed via C ABI.

use std::os::raw::c_int;

/// Current mode of the swapper.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(C)]
pub enum KsMode {
    /// Pass keys through untouched.
    Off = 0,
    /// Convert typed Latin characters to Thai (Kedmanee positions).
    EnToTh = 1,
    /// Convert typed Thai characters to Latin.
    ThToEn = 2,
}

pub struct KsState {
    mode: KsMode,
}

// Kedmanee layout, unshifted then shifted, keyed by the US-QWERTY character.
const EN: &str = concat!(
    "`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./",
    "~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?"
);
const TH: &str = concat!(
    "_ๅ/-ภถุึคตจขชๆไำพะัีรนยบลฃฟหกดเ้่าสวงผปแอิืทมใฝ",
    "%+๑๒๓๔ู฿๕๖๗๘๙๐\"ฎฑธํ๊ณฯญฐ,ฅฤฆฏโฌ็๋ษศซ.()ฉฮฺ์?ฒฬฦ"
);

fn en_chars() -> Vec<char> {
    EN.chars().collect()
}
fn th_chars() -> Vec<char> {
    TH.chars().collect()
}

/// Map a character according to the given mode; unmapped chars are returned as-is.
fn map_char(mode: KsMode, c: u32) -> u32 {
    let ch = match char::from_u32(c) {
        Some(ch) => ch,
        None => return c,
    };
    let (en, th) = (en_chars(), th_chars());
    let n = en.len().min(th.len());
    match mode {
        KsMode::Off => c,
        KsMode::EnToTh => en[..n]
            .iter()
            .position(|&e| e == ch)
            .map_or(c, |i| th[i] as u32),
        KsMode::ThToEn => th[..n]
            .iter()
            .position(|&t| t == ch)
            .map_or(c, |i| en[i] as u32),
    }
}

#[no_mangle]
pub extern "C" fn keyswap_new() -> *mut KsState {
    Box::into_raw(Box::new(KsState { mode: KsMode::Off }))
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_free(s: *mut KsState) {
    if !s.is_null() {
        drop(Box::from_raw(s));
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_set_mode(s: *mut KsState, mode: c_int) {
    if let Some(s) = s.as_mut() {
        s.mode = match mode {
            1 => KsMode::EnToTh,
            2 => KsMode::ThToEn,
            _ => KsMode::Off,
        };
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_get_mode(s: *const KsState) -> c_int {
    s.as_ref().map_or(0, |s| s.mode as c_int)
}

/// Cycle Off -> EnToTh -> ThToEn -> Off. Returns the new mode.
#[no_mangle]
pub unsafe extern "C" fn keyswap_toggle(s: *mut KsState) -> c_int {
    match s.as_mut() {
        Some(s) => {
            s.mode = match s.mode {
                KsMode::Off => KsMode::EnToTh,
                KsMode::EnToTh => KsMode::ThToEn,
                KsMode::ThToEn => KsMode::Off,
            };
            s.mode as c_int
        }
        None => 0,
    }
}

/// Map a Unicode scalar under the current mode. Returns the input if unmapped.
#[no_mangle]
pub unsafe extern "C" fn keyswap_map(s: *const KsState, codepoint: u32) -> u32 {
    match s.as_ref() {
        Some(s) => map_char(s.mode, codepoint),
        None => codepoint,
    }
}

/// Map a codepoint with an explicit direction (1 = EN->TH, 2 = TH->EN).
#[no_mangle]
pub extern "C" fn keyswap_map_dir(dir: c_int, codepoint: u32) -> u32 {
    let mode = match dir {
        1 => KsMode::EnToTh,
        2 => KsMode::ThToEn,
        _ => KsMode::Off,
    };
    map_char(mode, codepoint)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tables_aligned() {
        assert_eq!(en_chars().len(), th_chars().len());
    }

    #[test]
    fn cycle() {
        unsafe {
            let s = keyswap_new();
            assert_eq!(keyswap_toggle(s), 1);
            assert_eq!(keyswap_toggle(s), 2);
            assert_eq!(keyswap_toggle(s), 0);
            keyswap_free(s);
        }
    }

    #[test]
    fn maps_basic() {
        assert_eq!(map_char(KsMode::EnToTh, 'a' as u32), 'ฟ' as u32);
        assert_eq!(map_char(KsMode::ThToEn, 'ฟ' as u32), 'a' as u32);
    }
}
