//! Zero-allocation keyboard layout mapping (US-QWERTY <-> Thai Kedmanee / Pattachote).

use crate::KsMode;

/// Built-in Thai keyboard layouts.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
#[repr(C)]
pub enum Layout {
    #[default]
    Kedmanee = 0,
    Pattachote = 1,
}

/// Returns true if `c` is in the Unicode Thai block (U+0E00..=U+0E7F).
#[inline]
pub const fn is_thai_char(c: char) -> bool {
    let v = c as u32;
    v >= 0x0E00 && v <= 0x0E7F
}

/// Returns true if `s` contains at least one Thai character.
pub fn contains_thai(s: &str) -> bool {
    s.chars().any(is_thai_char)
}

/// Compile-time O(1) lookup tables for a 1:1 ASCII <-> Thai layout.
pub struct LayoutTable {
    en_to_th: [char; 128],
    th_to_en: [char; 128],
}

impl LayoutTable {
    const fn from_pairs(en: &[u8], th: &[char]) -> Self {
        let mut en_to_th = ['\0'; 128];
        let mut th_to_en = ['\0'; 128];
        let len = if en.len() < th.len() { en.len() } else { th.len() };
        let mut i = 0;
        while i < len {
            let e = en[i];
            let t = th[i];
            if (e as usize) < 128 {
                en_to_th[e as usize] = t;
            }
            let tv = t as u32;
            if tv >= 0x0E00 && tv <= 0x0E7F {
                th_to_en[(tv - 0x0E00) as usize] = e as char;
            }
            i += 1;
        }
        Self { en_to_th, th_to_en }
    }

    #[inline]
    pub const fn map_char(&self, mode: KsMode, ch: char) -> char {
        match mode {
            KsMode::Off => ch,
            KsMode::EnToTh => {
                let v = ch as u32;
                if v < 128 {
                    let mapped = self.en_to_th[v as usize];
                    if mapped != '\0' {
                        return mapped;
                    }
                }
                ch
            }
            KsMode::ThToEn => {
                let v = ch as u32;
                if v >= 0x0E00 && v <= 0x0E7F {
                    let mapped = self.th_to_en[(v - 0x0E00) as usize];
                    if mapped != '\0' {
                        return mapped;
                    }
                }
                ch
            }
        }
    }
}

const US_QWERTY: &[u8] = concat!(
    "`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./",
    "~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?"
)
.as_bytes();

const KEDMANEE_TH: [char; 94] = [
    // Unshifted
    '_', 'ๅ', '/', '-', 'ภ', 'ถ', 'ุ', 'ึ', 'ค', 'ต', 'จ', 'ข', 'ช',
    'ๆ', 'ไ', 'ำ', 'พ', 'ะ', 'ั', 'ี', 'ร', 'น', 'ย', 'บ', 'ล', 'ฃ',
    'ฟ', 'ห', 'ก', 'ด', 'เ', '้', '่', 'า', 'ส', 'ว', 'ง',
    'ผ', 'ป', 'แ', 'อ', 'ิ', 'ื', 'ท', 'ม', 'ใ', 'ฝ',
    // Shifted
    '%', '+', '๑', '๒', '๓', '๔', 'ู', '฿', '๕', '๖', '๗', '๘', '๙',
    '๐', '"', 'ฎ', 'ฑ', 'ธ', 'ํ', '๊', 'ณ', 'ฯ', 'ญ', 'ฐ', ',', 'ฅ',
    'ฤ', 'ฆ', 'ฏ', 'โ', 'ฌ', '็', '๋', 'ษ', 'ศ', 'ซ', '.',
    '(', ')', 'ฉ', 'ฮ', 'ฺ', '์', '?', 'ฒ', 'ฬ', 'ฦ',
];

const PATTACHOTE_TH: [char; 94] = [
    // Unshifted
    '_', '=', '๒', '๓', '๔', '๕', 'ู', '๗', '๘', '๙', '๐', '๑', '๖',
    '็', 'ต', 'ย', 'อ', 'ร', '่', 'ด', 'ม', 'ว', 'แ', 'ใ', 'ฌ', 'ฅ',
    '้', 'ท', 'ง', 'ก', 'ั', 'ี', 'า', 'น', 'เ', 'ไ', 'ข',
    'บ', 'ป', 'ล', 'ห', 'ิ', 'ค', 'ส', 'ะ', 'จ', 'พ',
    // Shifted
    '฿', '+', '"', '/', ',', '?', 'ุ', '_', '.', '(', ')', '-', '%',
    '๊', 'ฤ', 'ๆ', 'ญ', 'ษ', 'ึ', 'ฝ', 'ซ', 'ถ', 'ฒ', 'ฯ', 'ฦ', 'ฃ',
    '๋', 'ธ', 'ำ', 'ณ', '์', 'ื', 'ผ', 'ช', 'โ', 'ฆ', 'ฑ',
    'ฎ', 'ฏ', 'ฐ', 'ภ', 'ั', 'ศ', 'ฮ', 'ฟ', 'ฉ', 'ฬ',
];

static KEDMANEE_TABLE: LayoutTable = LayoutTable::from_pairs(US_QWERTY, &KEDMANEE_TH);
static PATTACHOTE_TABLE: LayoutTable = LayoutTable::from_pairs(US_QWERTY, &PATTACHOTE_TH);

#[inline]
pub fn table(layout: Layout) -> &'static LayoutTable {
    match layout {
        Layout::Kedmanee => &KEDMANEE_TABLE,
        Layout::Pattachote => &PATTACHOTE_TABLE,
    }
}

/// Map a single character under the given layout and mode.
#[inline]
pub fn map_char(layout: Layout, mode: KsMode, ch: char) -> char {
    table(layout).map_char(mode, ch)
}

/// Map a whole string under the given layout and mode, preserving characters
/// that already belong to the target script.
pub fn map_str(layout: Layout, mode: KsMode, s: &str) -> String {
    let t = table(layout);
    s.chars()
        .map(|ch| {
            let thai = is_thai_char(ch);
            if mode == KsMode::ThToEn && !thai {
                return ch;
            }
            if mode == KsMode::EnToTh && thai {
                return ch;
            }
            t.map_char(mode, ch)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kedmanee_roundtrip_basic() {
        assert_eq!(map_char(Layout::Kedmanee, KsMode::EnToTh, 'a'), 'ฟ');
        assert_eq!(map_char(Layout::Kedmanee, KsMode::ThToEn, 'ฟ'), 'a');
        assert_eq!(map_str(Layout::Kedmanee, KsMode::EnToTh, "asdf"), "ฟหกด");
        assert_eq!(map_str(Layout::Kedmanee, KsMode::ThToEn, "ฟหกด"), "asdf");
    }

    #[test]
    fn pattachote_basic() {
        assert_eq!(map_char(Layout::Pattachote, KsMode::EnToTh, 'f'), 'ก');
        assert_eq!(map_char(Layout::Pattachote, KsMode::ThToEn, 'ก'), 'f');
    }

    #[test]
    fn preserves_target_script() {
        assert_eq!(map_str(Layout::Kedmanee, KsMode::EnToTh, "ไทยabc"), "ไทยฟิแ");
        assert_eq!(map_str(Layout::Kedmanee, KsMode::ThToEn, "hiฟหกด"), "hiasdf");
    }
}
