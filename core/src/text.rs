//! Text tokenization (Thai / non-Thai / whitespace) and minimal edit diffing.

use crate::keymap::is_thai_char;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum TokenKind {
    Space,
    Thai,
    Other,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Token<'a> {
    pub text: &'a str,
    pub kind: TokenKind,
}

/// Split `s` into contiguous runs of whitespace, Thai, and other characters.
/// This keeps mixed strings like `"เปิดgithub"` separated so each script can be evaluated independently.
pub fn tokenize(s: &str) -> Vec<Token<'_>> {
    let mut out = Vec::new();
    let mut start = 0;
    let mut cur_kind: Option<TokenKind> = None;

    for (idx, ch) in s.char_indices() {
        let kind = if ch.is_whitespace() {
            TokenKind::Space
        } else if is_thai_char(ch) {
            TokenKind::Thai
        } else {
            TokenKind::Other
        };
        if let Some(prev) = cur_kind {
            if prev != kind {
                out.push(Token {
                    text: &s[start..idx],
                    kind: prev,
                });
                start = idx;
                cur_kind = Some(kind);
            }
        } else {
            cur_kind = Some(kind);
        }
    }

    if let Some(kind) = cur_kind {
        out.push(Token {
            text: &s[start..],
            kind,
        });
    }

    out
}

/// Minimal edit instruction to transform `old` into `new`:
/// send `delete_chars` backspaces, then insert `insert`.
#[derive(Clone, PartialEq, Eq, Debug)]
pub struct EditDiff {
    pub delete_chars: usize,
    pub insert: String,
}

pub fn compute_diff(old: &str, new: &str) -> EditDiff {
    let old_chars: Vec<char> = old.chars().collect();
    let new_chars: Vec<char> = new.chars().collect();
    let mut prefix = 0;
    while prefix < old_chars.len()
        && prefix < new_chars.len()
        && old_chars[prefix] == new_chars[prefix]
    {
        prefix += 1;
    }
    EditDiff {
        delete_chars: old_chars.len() - prefix,
        insert: new_chars[prefix..].iter().collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokenizes_mixed_text() {
        let toks = tokenize("เปิดgithub ทดสอบ");
        assert_eq!(
            toks,
            vec![
                Token { text: "เปิด", kind: TokenKind::Thai },
                Token { text: "github", kind: TokenKind::Other },
                Token { text: " ", kind: TokenKind::Space },
                Token { text: "ทดสอบ", kind: TokenKind::Thai },
            ]
        );
    }

    #[test]
    fn computes_minimal_diff() {
        let d = compute_diff("สวัสดี asdf", "สวัสดี ฟหกด");
        assert_eq!(d.delete_chars, 4);
        assert_eq!(d.insert, "ฟหกด");

        let same = compute_diff("hello", "hello");
        assert_eq!(same.delete_chars, 0);
        assert_eq!(same.insert, "");
    }
}
