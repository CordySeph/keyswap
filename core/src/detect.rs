//! Cross-platform EN<->TH mistype detection, auto-correct decision, and full-text conversion.

use crate::keymap::{contains_thai, map_str, Layout};
use crate::text::{tokenize, TokenKind};
use crate::thai::is_valid_orthography;
use crate::wordlist::WordLists;
use crate::KsMode;

/// Common short English words and developer terms that might otherwise look ambiguous.
const COMMON_EN: &[&str] = &[
    "the", "and", "for", "you", "not", "are", "but", "all", "can", "had", "her", "was", "one",
    "our", "out", "day", "get", "has", "him", "his", "how", "its", "may", "new", "now", "old",
    "see", "two", "way", "who", "did", "let", "put", "say", "she", "too", "use", "yes", "yet",
    "app", "api", "git", "sql", "ssh", "url", "dev", "run", "set", "add", "fix", "log", "doc",
    "src", "lib", "bin", "cmd", "key", "mac", "win", "end", "top", "box", "tab", "var", "int",
    "str", "fmt", "err", "nil", "null", "true", "false", "test", "code", "file", "push", "pull",
    "sync", "init", "main", "type", "func", "void", "char", "bool", "enum", "impl", "pub", "mod",
    "try", "why", "fly", "sky", "cry", "dry", "gym", "spy", "shy",
];

fn is_ascii_vowel(b: u8) -> bool {
    matches!(b.to_ascii_lowercase(), b'a' | b'e' | b'i' | b'o' | b'u' | b'y')
}

/// Pure-Rust heuristic for whether `w` looks like a real English word.
/// OS shells with a native spell checker (e.g. macOS `NSSpellChecker`) can layer
/// that on top, while Windows/Linux can rely on this directly.
pub fn looks_like_english_word(w: &str) -> bool {
    if w.len() < 3 {
        return false;
    }
    if !w.bytes().all(|b| b.is_ascii_alphabetic() || b == b'\'') {
        return false;
    }
    let lower = w.to_ascii_lowercase();
    if COMMON_EN.contains(&lower.as_str()) {
        return true;
    }

    // Must contain at least one vowel.
    if !lower.bytes().any(is_ascii_vowel) {
        return false;
    }

    // Reject 3+ identical consecutive letters or 5+ consecutive consonants.
    let bytes = lower.as_bytes();
    let mut same_run = 1usize;
    let mut cons_run = if is_ascii_vowel(bytes[0]) || bytes[0] == b'\'' { 0 } else { 1 };
    for i in 1..bytes.len() {
        if bytes[i] == bytes[i - 1] {
            same_run += 1;
            if same_run >= 3 {
                return false;
            }
        } else {
            same_run = 1;
        }
        if is_ascii_vowel(bytes[i]) || bytes[i] == b'\'' {
            cons_run = 0;
        } else {
            cons_run += 1;
            if cons_run >= 5 {
                return false;
            }
        }
    }

    // Reject internal uppercase after lowercase except simple camelCase-like patterns:
    // mistyped Thai often has random shifted letters like "l;ylf" (already caught by non-alpha)
    // or "gV" / "oK".
    let has_lower = w.bytes().any(|b| b.is_ascii_lowercase());
    let has_non_leading_upper = w.bytes().skip(1).any(|b| b.is_ascii_uppercase());
    if has_lower && has_non_leading_upper {
        return false;
    }

    true
}

/// Latin word that is not English but turns into structurally valid Thai.
pub fn is_mistyped_latin(word: &str, layout: Layout, lists: &WordLists) -> bool {
    if lists.never.contains(word) {
        return false;
    }
    if lists.always.contains(word) {
        return true;
    }
    if contains_thai(word) || looks_like_english_word(word) {
        return false;
    }
    let mapped = map_str(layout, KsMode::EnToTh, word);
    is_valid_orthography(&mapped)
}

/// Thai word that violates Thai orthographic structure (English typed on Thai layout).
pub fn is_mistyped_thai(word: &str, lists: &WordLists) -> bool {
    if lists.never.contains(word) {
        return false;
    }
    if lists.always.contains(word) {
        return contains_thai(word);
    }
    contains_thai(word) && !is_valid_orthography(word)
}

/// Decide whether a typed word (just before Space) should be auto-corrected.
/// Returns `Some((converted_word, direction))` if auto-correct should trigger.
pub fn suggest_auto_correct(
    word: &str,
    layout: Layout,
    lists: &WordLists,
) -> Option<(String, KsMode)> {
    if word.chars().count() < 3 {
        return None;
    }
    let lower = word.to_ascii_lowercase();
    if word.contains('@') || lower.contains("http") || lower.contains("www") {
        return None;
    }
    if lists.never.contains(word) {
        return None;
    }

    let dir = if lists.always.contains(word) {
        if contains_thai(word) {
            KsMode::ThToEn
        } else {
            KsMode::EnToTh
        }
    } else if is_mistyped_latin(word, layout, lists) {
        // Skip pure numbers/symbols and short all-caps acronyms (digits 4-0 map to Thai ภถุึคตจ).
        if !word.chars().any(|c| c.is_alphabetic()) {
            return None;
        }
        if word.len() <= 5 && word == word.to_uppercase() {
            return None;
        }
        KsMode::EnToTh
    } else if is_mistyped_thai(word, lists) {
        let candidate = map_str(layout, KsMode::ThToEn, word);
        if !looks_like_english_word(&candidate) {
            return None;
        }
        KsMode::ThToEn
    } else {
        return None;
    };

    let converted = map_str(layout, dir, word);
    if converted == word {
        None
    } else {
        Some((converted, dir))
    }
}

/// If any word looks like Thai typed on the English layout, convert EN->TH (`false`).
/// Otherwise, if any word contains Thai, convert TH->EN (`true`).
pub fn wants_english(text: &str, layout: Layout, lists: &WordLists) -> bool {
    let words: Vec<&str> = tokenize(text)
        .into_iter()
        .filter(|t| t.kind != TokenKind::Space)
        .map(|t| t.text)
        .collect();
    if words.iter().any(|w| is_mistyped_latin(w, layout, lists)) {
        return false;
    }
    words.iter().any(|w| contains_thai(w))
}

/// Convert `text` in direction `dir`, preserving whitespace and non-mistyped words when possible.
pub fn convert_text(text: &str, layout: Layout, dir: KsMode, lists: &WordLists) -> String {
    let toks = tokenize(text);
    let flagged = match dir {
        KsMode::EnToTh => toks
            .iter()
            .any(|t| t.kind != TokenKind::Space && is_mistyped_latin(t.text, layout, lists)),
        KsMode::ThToEn => toks
            .iter()
            .any(|t| t.kind != TokenKind::Space && is_mistyped_thai(t.text, lists)),
        KsMode::Off => false,
    };

    let mut out = String::with_capacity(text.len());
    for t in toks {
        if t.kind == TokenKind::Space {
            out.push_str(t.text);
        } else {
            let should = if flagged {
                match dir {
                    KsMode::EnToTh => is_mistyped_latin(t.text, layout, lists),
                    KsMode::ThToEn => is_mistyped_thai(t.text, lists),
                    KsMode::Off => false,
                }
            } else {
                match dir {
                    KsMode::EnToTh => !looks_like_english_word(t.text),
                    KsMode::ThToEn => true,
                    KsMode::Off => false,
                }
            };
            if should {
                out.push_str(&map_str(layout, dir, t.text));
            } else {
                out.push_str(t.text);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_mistyped_thai_word_on_en_layout() {
        let lists = WordLists::new();
        // "l;ylfu" -> "สวัสดี" on Kedmanee
        let res = suggest_auto_correct("l;ylfu", Layout::Kedmanee, &lists);
        assert_eq!(res, Some(("สวัสดี".to_string(), KsMode::EnToTh)));
        // "8iy[" -> "ครับ" (uses digit '8' for 'ค')
        let khrap = suggest_auto_correct("8iy[", Layout::Kedmanee, &lists);
        assert_eq!(khrap, Some(("ครับ".to_string(), KsMode::EnToTh)));
        // Pure numbers are still skipped
        assert_eq!(suggest_auto_correct("12345", Layout::Kedmanee, &lists), None);
    }

    #[test]
    fn skips_real_english_urls_and_acronyms() {
        let lists = WordLists::new();
        assert_eq!(suggest_auto_correct("hello", Layout::Kedmanee, &lists), None);
        assert_eq!(suggest_auto_correct("API", Layout::Kedmanee, &lists), None);
        assert_eq!(suggest_auto_correct("https://a.co", Layout::Kedmanee, &lists), None);
        assert_eq!(suggest_auto_correct("user@test.com", Layout::Kedmanee, &lists), None);
    }

    #[test]
    fn respects_always_and_never_lists() {
        let mut lists = WordLists::new();
        lists.never.insert("l;ylfu".into());
        assert_eq!(suggest_auto_correct("l;ylfu", Layout::Kedmanee, &lists), None);

        lists.always.insert("asdf".into());
        assert_eq!(
            suggest_auto_correct("asdf", Layout::Kedmanee, &lists),
            Some(("ฟหกด".to_string(), KsMode::EnToTh))
        );
    }

    #[test]
    fn converts_mixed_text_cleanly() {
        let lists = WordLists::new();
        let out = convert_text("hello l;ylfu", Layout::Kedmanee, KsMode::EnToTh, &lists);
        assert_eq!(out, "hello สวัสดี");
    }
}
