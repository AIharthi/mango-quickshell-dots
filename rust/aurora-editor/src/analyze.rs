use crate::json::JsonOut;

pub struct OutlineHeading {
    pub level: u8,
    pub text: String,
    pub line: usize,
}

pub struct DocStats {
    pub words: usize,
    pub chars: usize,
    pub chars_no_spaces: usize,
    pub lines: usize,
    pub paragraphs: usize,
    pub sentences: usize,
    pub reading_time_sec: usize,
    pub speaking_time_sec: usize,
    pub pages_single: f64,
    pub pages_double: f64,
    pub flesch_ease: f64,
    pub grade_level: f64,
    pub tasks_done: usize,
    pub tasks_total: usize,
    pub outline: Vec<OutlineHeading>,
}

pub fn estimate_syllables(word: &str) -> usize {
    let letters: Vec<char> = word
        .chars()
        .filter(|c| c.is_ascii_alphabetic())
        .map(|c| c.to_ascii_lowercase())
        .collect();
    if letters.is_empty() {
        return 0;
    }
    if letters.len() <= 3 {
        return 1;
    }
    let is_vowel = |c: char| matches!(c, 'a' | 'e' | 'i' | 'o' | 'u' | 'y');
    let mut groups = 0usize;
    let mut prev_v = false;
    for &ch in &letters {
        let v = is_vowel(ch);
        if v && !prev_v {
            groups += 1;
        }
        prev_v = v;
    }
    let len = letters.len();
    if letters[len - 1] == 'e'
        && !(len >= 2 && letters[len - 2] == 'l' && len >= 3 && !is_vowel(letters[len - 3]))
        && groups > 1
    {
        groups -= 1;
    }
    groups.max(1)
}

pub fn analyze_document(text: &str) -> DocStats {
    let chars = text.chars().count();
    let chars_no_spaces = text.chars().filter(|c| !c.is_whitespace()).count();
    let lines = if text.is_empty() {
        1
    } else {
        text.lines().count()
    };

    let mut words = 0usize;
    let mut syllables = 0usize;
    let mut sentences = 0usize;
    let mut paragraphs = 0usize;
    let mut in_para = false;
    let mut in_code_fence = false;
    let mut tasks_done = 0usize;
    let mut tasks_total = 0usize;
    let mut outline = Vec::new();

    for (idx, raw_line) in text.lines().enumerate() {
        let trimmed = raw_line.trim();
        if trimmed.starts_with("```") {
            in_code_fence = !in_code_fence;
            continue;
        }
        if !in_code_fence && trimmed.starts_with('#') {
            let level = trimmed.bytes().take_while(|&b| b == b'#').count();
            if (1..=6).contains(&level) {
                let rest = trimmed[level..].trim();
                if !rest.is_empty() {
                    outline.push(OutlineHeading {
                        level: level as u8,
                        text: rest.to_string(),
                        line: idx + 1,
                    });
                }
            }
        }
        if !in_code_fence {
            if let Some(after_dash) = trimmed
                .strip_prefix("- ")
                .or_else(|| trimmed.strip_prefix("* "))
            {
                if after_dash.starts_with("[ ] ") || after_dash == "[ ]" {
                    tasks_total += 1;
                } else if after_dash.starts_with("[x] ")
                    || after_dash.starts_with("[X] ")
                    || after_dash == "[x]"
                    || after_dash == "[X]"
                {
                    tasks_total += 1;
                    tasks_done += 1;
                }
            }
        }

        if trimmed.is_empty() {
            in_para = false;
        } else {
            if !in_para {
                paragraphs += 1;
                in_para = true;
            }
            for tok in trimmed.split_whitespace() {
                let has_alnum = tok.chars().any(|c| c.is_alphanumeric());
                if has_alnum {
                    words += 1;
                    let syl = estimate_syllables(tok);
                    syllables += syl.max(1);
                }
                if tok.ends_with('.') || tok.ends_with('!') || tok.ends_with('?') {
                    sentences += 1;
                }
            }
        }
    }

    if words > 0 && sentences == 0 {
        sentences = 1;
    }

    let reading_time_sec = if words == 0 {
        0
    } else {
        ((words as f64 / 225.0) * 60.0).ceil() as usize
    };
    let speaking_time_sec = if words == 0 {
        0
    } else {
        ((words as f64 / 135.0) * 60.0).ceil() as usize
    };
    let pages_single = (words as f64) / 500.0;
    let pages_double = (words as f64) / 250.0;

    let (flesch_ease, grade_level) = if words >= 5 && sentences >= 1 {
        let w = words as f64;
        let s = sentences as f64;
        let sy = syllables as f64;
        let ease = (206.835 - 1.015 * (w / s) - 84.6 * (sy / w)).clamp(0.0, 100.0);
        let grade = (0.39 * (w / s) + 11.8 * (sy / w) - 15.59).clamp(0.0, 20.0);
        (ease, grade)
    } else {
        (100.0, 0.0)
    };

    DocStats {
        words,
        chars,
        chars_no_spaces,
        lines,
        paragraphs,
        sentences,
        reading_time_sec,
        speaking_time_sec,
        pages_single,
        pages_double,
        flesch_ease,
        grade_level,
        tasks_done,
        tasks_total,
        outline,
    }
}

pub fn stats_to_json(st: &DocStats) -> String {
    let mut o = JsonOut::with_capacity(512 + st.outline.len() * 64);
    o.obj_start();
    o.kv_u64("words", st.words as u64);
    o.kv_u64("chars", st.chars as u64);
    o.kv_u64("charsNoSpaces", st.chars_no_spaces as u64);
    o.kv_u64("lines", st.lines as u64);
    o.kv_u64("paragraphs", st.paragraphs as u64);
    o.kv_u64("sentences", st.sentences as u64);
    o.kv_u64("readingTimeSec", st.reading_time_sec as u64);
    o.kv_u64("speakingTimeSec", st.speaking_time_sec as u64);
    o.kv_f64("pagesSingle", st.pages_single, 1);
    o.kv_f64("pagesDouble", st.pages_double, 1);
    o.kv_f64("fleschEase", st.flesch_ease, 1);
    o.kv_f64("gradeLevel", st.grade_level, 1);
    o.kv_u64("tasksDone", st.tasks_done as u64);
    o.kv_u64("tasksTotal", st.tasks_total as u64);
    o.key("outline");
    o.arr_start();
    for h in &st.outline {
        o.obj_start();
        o.kv_u64("level", h.level as u64);
        o.kv_str("text", &h.text);
        o.kv_u64("line", h.line as u64);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn find_matches_json(text: &str, query: &str, case_sensitive: bool) -> String {
    let mut matches: Vec<(usize, usize, usize)> = Vec::new(); // char_start, char_end, line
    if !query.is_empty() {
        let hay = if case_sensitive {
            text.to_string()
        } else {
            text.to_lowercase()
        };
        let needle = if case_sensitive {
            query.to_string()
        } else {
            query.to_lowercase()
        };
        let q_chars = query.chars().count();
        let mut search_from = 0usize;
        while let Some(rel_idx) = hay[search_from..].find(&needle) {
            let abs_byte = search_from + rel_idx;
            if text.is_char_boundary(abs_byte) {
                let prefix = &text[..abs_byte];
                let char_start = prefix.chars().count();
                let line = prefix.bytes().filter(|&b| b == b'\n').count() + 1;
                matches.push((char_start, char_start + q_chars, line));
                if matches.len() >= 500 {
                    break;
                }
            }
            search_from = abs_byte + needle.len().max(1);
        }
    }
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_u64("count", matches.len() as u64);
    o.key("matches");
    o.arr_start();
    for (s, e, ln) in matches {
        o.obj_start();
        o.kv_u64("start", s as u64);
        o.kv_u64("end", e as u64);
        o.kv_u64("line", ln as u64);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn analytics_counts_outline_and_tasks() {
        let sample = "# Essay Title\n\nThis is a clear sentence. Here is another one!\n\n## Methods\n- [x] Done task\n- [ ] Pending task\n";
        let st = analyze_document(sample);
        assert!(st.words >= 15);
        assert_eq!(st.sentences, 2);
        assert_eq!(st.tasks_done, 1);
        assert_eq!(st.tasks_total, 2);
        assert_eq!(st.outline.len(), 2);
        assert_eq!(st.outline[0].level, 1);
        assert_eq!(st.outline[1].text, "Methods");
        assert!(estimate_syllables("university") >= 4);
    }

    #[test]
    fn find_matches_case_insensitive() {
        let res = find_matches_json("Hello world\nhello again", "hello", false);
        assert!(res.contains("\"count\":2"));
    }
}
