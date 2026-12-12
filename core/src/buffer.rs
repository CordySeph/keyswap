//! Keystroke buffer with space-boundary word isolation and auto-correct undo tracking.

use crate::KsMode;

const MAX_BUFFER_LEN: usize = 500;

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct LastAuto {
    pub original: String,
    pub converted: String,
    pub dir: KsMode,
}

#[derive(Default, Debug)]
pub struct TypedBuffer {
    entries: Vec<String>,
    last_auto: Option<LastAuto>,
}

impl TypedBuffer {
    pub fn new() -> Self {
        Self::default()
    }

    /// Push a newly typed keystroke. If the buffer ended with a space, the previous
    /// word is discarded so subsequent conversions only affect the new word.
    pub fn push(&mut self, s: &str) {
        if self.entries.last().map(String::as_str) == Some(" ") {
            self.entries.clear();
            self.last_auto = None;
        }
        self.entries.push(s.to_string());
        if self.entries.len() > MAX_BUFFER_LEN {
            self.entries.remove(0);
        }
    }

    pub fn backspace(&mut self) {
        self.entries.pop();
    }

    pub fn clear(&mut self) {
        self.entries.clear();
        self.last_auto = None;
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn text(&self) -> String {
        self.entries.concat()
    }

    /// Replace the entire buffer with `text` (split into scalar strings) and clear `last_auto`.
    pub fn replace_with(&mut self, text: &str) {
        self.entries = text.chars().map(|c| c.to_string()).collect();
        self.last_auto = None;
    }

    /// Record an automatic correction triggered on Space.
    pub fn record_auto_correct(&mut self, original: String, converted: String, dir: KsMode) {
        let mut next = converted.clone();
        next.push(' ');
        self.entries = next.chars().map(|c| c.to_string()).collect();
        self.last_auto = Some(LastAuto {
            original,
            converted,
            dir,
        });
    }

    /// If the buffer currently ends with the last auto-corrected word + space,
    /// consume `last_auto` and return `(restored_text, original_word, target_mode)`.
    pub fn take_auto_undo(&mut self) -> Option<(String, String, KsMode)> {
        let la = self.last_auto.take()?;
        let cur = self.text();
        let expected = format!("{} ", la.converted);
        if cur.ends_with(&expected) {
            let prefix_len = cur.len() - expected.len();
            let restored = format!("{}{} ", &cur[..prefix_len], la.original);
            let revert_mode = match la.dir {
                KsMode::EnToTh => KsMode::ThToEn,
                KsMode::ThToEn => KsMode::EnToTh,
                KsMode::Off => KsMode::Off,
            };
            Some((restored, la.original, revert_mode))
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resets_after_space_when_new_word_starts() {
        let mut buf = TypedBuffer::new();
        for c in ["ส", "วั", "ส", "ดี", " "] {
            buf.push(c);
        }
        assert_eq!(buf.text(), "สวัสดี ");

        // Starting a new word cuts off the word before the space.
        buf.push("a");
        buf.push("s");
        buf.push("d");
        buf.push("f");
        assert_eq!(buf.text(), "asdf");
    }

    #[test]
    fn supports_undo_right_after_auto_correct() {
        let mut buf = TypedBuffer::new();
        buf.record_auto_correct("asdf".into(), "ฟหกด".into(), KsMode::EnToTh);
        assert_eq!(buf.text(), "ฟหกด ");

        let undo = buf.take_auto_undo();
        assert_eq!(undo, Some(("asdf ".into(), "asdf".into(), KsMode::ThToEn)));
    }

    #[test]
    fn clears_auto_undo_once_next_word_starts() {
        let mut buf = TypedBuffer::new();
        buf.record_auto_correct("asdf".into(), "ฟหกด".into(), KsMode::EnToTh);
        buf.push("x");
        assert_eq!(buf.text(), "x");
        assert_eq!(buf.take_auto_undo(), None);
    }
}
