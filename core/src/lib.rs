//! keyswap core: cross-platform state machine, zero-alloc EN<->TH key mapping,
//! Thai orthographic validation, tokenization, diffing, and typed buffer management.

pub mod buffer;
pub mod detect;
pub mod keymap;
pub mod text;
pub mod thai;
pub mod wordlist;

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};

pub use buffer::TypedBuffer;
pub use keymap::Layout;
pub use wordlist::WordLists;

/// Current mode of the swapper.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
#[repr(C)]
pub enum KsMode {
    /// Pass keys through untouched.
    #[default]
    Off = 0,
    /// Convert typed Latin characters to Thai.
    EnToTh = 1,
    /// Convert typed Thai characters to Latin.
    ThToEn = 2,
}

impl KsMode {
    pub const fn from_c_int(v: c_int) -> Self {
        match v {
            1 => Self::EnToTh,
            2 => Self::ThToEn,
            _ => Self::Off,
        }
    }
}

pub struct KsState {
    pub mode: KsMode,
    pub layout: Layout,
    pub buffer: TypedBuffer,
    pub lists: WordLists,
}

impl Default for KsState {
    fn default() -> Self {
        Self {
            mode: KsMode::Off,
            layout: Layout::Kedmanee,
            buffer: TypedBuffer::new(),
            lists: WordLists::new(),
        }
    }
}

fn map_codepoint(layout: Layout, mode: KsMode, codepoint: u32) -> u32 {
    match char::from_u32(codepoint) {
        Some(ch) => keymap::map_char(layout, mode, ch) as u32,
        None => codepoint,
    }
}

#[no_mangle]
pub extern "C" fn keyswap_new() -> *mut KsState {
    Box::into_raw(Box::new(KsState::default()))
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
        s.mode = KsMode::from_c_int(mode);
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_get_mode(s: *const KsState) -> c_int {
    s.as_ref().map_or(0, |s| s.mode as c_int)
}

/// Set the active Thai keyboard layout (0 = Kedmanee, 1 = Pattachote).
#[no_mangle]
pub unsafe extern "C" fn keyswap_set_layout(s: *mut KsState, layout: c_int) {
    if let Some(s) = s.as_mut() {
        s.layout = match layout {
            1 => Layout::Pattachote,
            _ => Layout::Kedmanee,
        };
    }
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

/// Map a Unicode scalar under the current mode and layout. Returns the input if unmapped.
#[no_mangle]
pub unsafe extern "C" fn keyswap_map(s: *const KsState, codepoint: u32) -> u32 {
    match s.as_ref() {
        Some(s) => map_codepoint(s.layout, s.mode, codepoint),
        None => codepoint,
    }
}

/// Map a codepoint with an explicit direction (1 = EN->TH, 2 = TH->EN) using Kedmanee.
#[no_mangle]
pub extern "C" fn keyswap_map_dir(dir: c_int, codepoint: u32) -> u32 {
    map_codepoint(Layout::Kedmanee, KsMode::from_c_int(dir), codepoint)
}

unsafe fn cstr_to_str<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    CStr::from_ptr(ptr).to_str().ok()
}

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_str_free(s: *mut c_char) {
    if !s.is_null() {
        drop(CString::from_raw(s));
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_is_valid_thai_orthography(utf8: *const c_char) -> bool {
    cstr_to_str(utf8).map_or(false, thai::is_valid_orthography)
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_push(s: *mut KsState, utf8: *const c_char) {
    if let (Some(s), Some(text)) = (s.as_mut(), cstr_to_str(utf8)) {
        s.buffer.push(text);
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_backspace(s: *mut KsState) {
    if let Some(s) = s.as_mut() {
        s.buffer.backspace();
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_clear(s: *mut KsState) {
    if let Some(s) = s.as_mut() {
        s.buffer.clear();
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_len(s: *const KsState) -> usize {
    s.as_ref().map_or(0, |s| s.buffer.len())
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_text(s: *const KsState) -> *mut c_char {
    match s.as_ref() {
        Some(s) => into_c_string(s.buffer.text()),
        None => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_replace(s: *mut KsState, utf8: *const c_char) {
    if let (Some(s), Some(text)) = (s.as_mut(), cstr_to_str(utf8)) {
        s.buffer.replace_with(text);
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_record_auto(
    s: *mut KsState,
    original: *const c_char,
    converted: *const c_char,
    dir: c_int,
) {
    if let (Some(s), Some(orig), Some(conv)) =
        (s.as_mut(), cstr_to_str(original), cstr_to_str(converted))
    {
        s.buffer
            .record_auto_correct(orig.to_string(), conv.to_string(), KsMode::from_c_int(dir));
    }
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_buf_take_auto_undo(
    s: *mut KsState,
    out_restored: *mut *mut c_char,
    out_original: *mut *mut c_char,
) -> c_int {
    let Some(s) = s.as_mut() else { return 0 };
    let Some((restored, original, revert_mode)) = s.buffer.take_auto_undo() else {
        return 0;
    };
    if !out_restored.is_null() {
        *out_restored = into_c_string(restored);
    }
    if !out_original.is_null() {
        *out_original = into_c_string(original);
    }
    revert_mode as c_int
}

#[no_mangle]
pub unsafe extern "C" fn keyswap_compute_diff(
    old_utf8: *const c_char,
    new_utf8: *const c_char,
    out_insert: *mut *mut c_char,
) -> usize {
    let (Some(old), Some(new)) = (cstr_to_str(old_utf8), cstr_to_str(new_utf8)) else {
        return 0;
    };
    let diff = text::compute_diff(old, new);
    if !out_insert.is_null() {
        *out_insert = into_c_string(diff.insert);
    }
    diff.delete_chars
}

/// Cross-platform auto-correct suggestion for a single word.
/// Returns direction (1 = EN->TH, 2 = TH->EN) and allocates `*out_converted` if suggested, else 0.
#[no_mangle]
pub unsafe extern "C" fn keyswap_suggest_auto_correct(
    s: *const KsState,
    word_utf8: *const c_char,
    out_converted: *mut *mut c_char,
) -> c_int {
    let (Some(s), Some(word)) = (s.as_ref(), cstr_to_str(word_utf8)) else {
        return 0;
    };
    let Some((converted, dir)) = detect::suggest_auto_correct(word, s.layout, &s.lists) else {
        return 0;
    };
    if !out_converted.is_null() {
        *out_converted = into_c_string(converted);
    }
    dir as c_int
}

/// Convert `text_utf8` using cross-platform detection (`dir`: 1 = EN->TH, 2 = TH->EN, 0 = auto).
#[no_mangle]
pub unsafe extern "C" fn keyswap_convert_text(
    s: *const KsState,
    text_utf8: *const c_char,
    dir: c_int,
) -> *mut c_char {
    let (Some(s), Some(text)) = (s.as_ref(), cstr_to_str(text_utf8)) else {
        return std::ptr::null_mut();
    };
    let resolved = match dir {
        1 => KsMode::EnToTh,
        2 => KsMode::ThToEn,
        _ => {
            if detect::wants_english(text, s.layout, &s.lists) {
                KsMode::ThToEn
            } else {
                KsMode::EnToTh
            }
        }
    };
    into_c_string(detect::convert_text(text, s.layout, resolved, &s.lists))
}

#[cfg(test)]
mod tests {
    use super::*;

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
        assert_eq!(keyswap_map_dir(1, 'a' as u32), 'ฟ' as u32);
        assert_eq!(keyswap_map_dir(2, 'ฟ' as u32), 'a' as u32);
    }

    #[test]
    fn switches_layout() {
        unsafe {
            let s = keyswap_new();
            keyswap_set_mode(s, 1);
            keyswap_set_layout(s, 1); // Pattachote
            assert_eq!(keyswap_map(s, 'f' as u32), 'ก' as u32);
            keyswap_free(s);
        }
    }
}
