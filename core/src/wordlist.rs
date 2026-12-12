//! User word lists (`always.txt` and `never.txt`) shared across all platforms.

use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::Path;

#[derive(Default, Debug, Clone)]
pub struct WordLists {
    pub always: HashSet<String>,
    pub never: HashSet<String>,
}

impl WordLists {
    pub fn new() -> Self {
        Self::default()
    }

    /// Parse newline-separated words, ignoring empty lines and `#` comments.
    pub fn parse(text: &str) -> HashSet<String> {
        text.lines()
            .map(str::trim)
            .filter(|line| !line.is_empty() && !line.starts_with('#'))
            .map(String::from)
            .collect()
    }

    /// Load `always.txt` and `never.txt` from `dir`, creating default files if missing.
    pub fn load_from_dir(&mut self, dir: &Path) {
        let _ = fs::create_dir_all(dir);
        let defaults = [
            (
                "always.txt",
                "# Words that are ALWAYS converted (as you typed them), one per line.\n",
            ),
            (
                "never.txt",
                "# Words that are NEVER converted, one per line.\n",
            ),
        ];
        for (name, header) in defaults {
            let path = dir.join(name);
            if !path.exists() {
                let _ = fs::write(&path, header);
            }
        }
        if let Ok(text) = fs::read_to_string(dir.join("always.txt")) {
            self.always = Self::parse(&text);
        }
        if let Ok(text) = fs::read_to_string(dir.join("never.txt")) {
            self.never = Self::parse(&text);
        }
    }

    /// Add `word` to the `never` list and optionally append it to `<dir>/never.txt`.
    pub fn add_never(&mut self, word: &str, dir: Option<&Path>) -> bool {
        if !self.never.insert(word.to_string()) {
            return false;
        }
        if let Some(d) = dir {
            if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(d.join("never.txt")) {
                let _ = writeln!(f, "{word}");
            }
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_comments_and_whitespace() {
        let set = WordLists::parse("# comment\n\n  hello  \nworld\n# another\n");
        assert!(set.contains("hello"));
        assert!(set.contains("world"));
        assert_eq!(set.len(), 2);
    }
}
