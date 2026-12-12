//! Pure-Rust Thai orthographic validation rules.
//!
//! Fast, OS-independent structural checks that reject impossible Thai
//! character sequences (e.g. English typed on a Thai layout).

use crate::keymap::is_thai_char;

#[inline]
pub const fn is_consonant(c: char) -> bool {
    let v = c as u32;
    v >= 0x0E01 && v <= 0x0E2E
}

#[inline]
pub const fn is_leading_vowel(c: char) -> bool {
    let v = c as u32;
    v >= 0x0E40 && v <= 0x0E44
}

#[inline]
pub const fn is_above_or_below_vowel(c: char) -> bool {
    let v = c as u32;
    v == 0x0E31 || (v >= 0x0E34 && v <= 0x0E3A) || v == 0x0E47
}

#[inline]
pub const fn is_tone_mark(c: char) -> bool {
    let v = c as u32;
    v >= 0x0E48 && v <= 0x0E4B
}

#[inline]
pub const fn is_combining_mark(c: char) -> bool {
    let v = c as u32;
    v == 0x0E31 || (v >= 0x0E34 && v <= 0x0E3A) || (v >= 0x0E47 && v <= 0x0E4E)
}

/// Returns true if `word` (ignoring surrounding ASCII punctuation/digits)
/// follows basic Thai orthographic structure.
pub fn is_valid_orthography(word: &str) -> bool {
    let trimmed = word.trim_matches(|c: char| !is_thai_char(c) && (c.is_ascii_punctuation() || c.is_ascii_digit()));
    let mut chars = trimmed.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !is_thai_char(first) || is_combining_mark(first) {
        return false;
    }

    let mut has_consonant = is_consonant(first);
    let mut prev = first;

    for ch in chars {
        if !is_thai_char(ch) {
            return false;
        }
        if is_consonant(ch) {
            has_consonant = true;
        }
        // Impossible consecutive combining marks.
        if is_tone_mark(prev) && is_tone_mark(ch) {
            return false;
        }
        if is_above_or_below_vowel(prev) && is_above_or_below_vowel(ch) {
            return false;
        }
        // Combining mark immediately after a leading vowel (เ, แ, โ, ใ, ไ) is invalid.
        if is_leading_vowel(prev) && is_combining_mark(ch) {
            return false;
        }
        prev = ch;
    }

    // A Thai word cannot end with a leading vowel and must contain at least one consonant.
    if is_leading_vowel(prev) || !has_consonant {
        return false;
    }

    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_real_thai() {
        assert!(is_valid_orthography("สวัสดี"));
        assert!(is_valid_orthography("ประเทศไทย"));
        assert!(is_valid_orthography("ทดสอบ."));
        assert!(is_valid_orthography("เก"));
        assert!(is_valid_orthography("(ไทย)"));
    }

    #[test]
    fn rejects_invalid_sequences() {
        assert!(!is_valid_orthography(""));
        assert!(!is_valid_orthography("hello"));
        assert!(!is_valid_orthography("้ก")); // leading tone mark
        assert!(!is_valid_orthography("ัา")); // leading vowel mark
        assert!(!is_valid_orthography("ก่้")); // double tone mark
        assert!(!is_valid_orthography("กิี")); // double above vowel
        assert!(!is_valid_orthography("เ้ก")); // tone mark after leading vowel
        assert!(!is_valid_orthography("\u{0E01}\u{0E40}")); // ends with leading vowel (ก + เ)
        assert!(!is_valid_orthography("เแ")); // no consonant
    }
}
