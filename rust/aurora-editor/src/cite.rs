use crate::json::{JsonOut, JsonVal};

pub struct CitationInput {
    pub style: String,
    pub authors: String,
    pub title: String,
    pub year: String,
    pub source: String,
    pub volume: String,
    pub pages: String,
    pub url: String,
}

fn first_author_surname(authors: &str) -> String {
    let first = authors.split([';', '&']).next().unwrap_or("").trim();
    if first.is_empty() {
        return "Author".to_string();
    }
    if let Some((last, _)) = first.split_once(',') {
        return last.trim().to_string();
    }
    first
        .split_whitespace()
        .last()
        .unwrap_or("Author")
        .to_string()
}

pub fn format_citation(inp: &CitationInput) -> (String, String) {
    let style = inp.style.trim().to_ascii_lowercase();
    let authors = if inp.authors.trim().is_empty() {
        "Unknown Author"
    } else {
        inp.authors.trim()
    };
    let title = if inp.title.trim().is_empty() {
        "Untitled Work"
    } else {
        inp.title.trim()
    };
    let year = if inp.year.trim().is_empty() {
        "n.d."
    } else {
        inp.year.trim()
    };
    let source = inp.source.trim();
    let volume = inp.volume.trim();
    let pages = inp.pages.trim();
    let url = inp.url.trim();
    let surname = first_author_surname(authors);

    match style.as_str() {
        "mla" => {
            let mut ref_str = format!("{authors}. \"{title}.\"");
            if !source.is_empty() {
                ref_str.push_str(&format!(" *{source}*"));
                if !volume.is_empty() {
                    ref_str.push_str(&format!(", vol. {volume}"));
                }
                if !year.is_empty() {
                    ref_str.push_str(&format!(", {year}"));
                }
                if !pages.is_empty() {
                    ref_str.push_str(&format!(", pp. {pages}"));
                }
                ref_str.push('.');
            } else if !year.is_empty() {
                ref_str.push_str(&format!(" {year}."));
            }
            if !url.is_empty() {
                ref_str.push_str(&format!(" {url}."));
            }
            let in_text = if !pages.is_empty() {
                format!("({surname} {pages})")
            } else {
                format!("({surname})")
            };
            (ref_str, in_text)
        }
        "chicago" => {
            let mut ref_str = format!("{authors}. \"{title}.\"");
            if !source.is_empty() {
                ref_str.push_str(&format!(" *{source}*"));
                if !volume.is_empty() {
                    ref_str.push_str(&format!(" {volume}"));
                }
            }
            ref_str.push_str(&format!(" ({year})"));
            if !pages.is_empty() {
                ref_str.push_str(&format!(": {pages}"));
            }
            ref_str.push('.');
            if !url.is_empty() {
                ref_str.push_str(&format!(" {url}."));
            }
            let in_text = if !pages.is_empty() {
                format!("({surname} {year}, {pages})")
            } else {
                format!("({surname} {year})")
            };
            (ref_str, in_text)
        }
        "ieee" => {
            let mut ref_str = format!("[1] {authors}, \"{title},\"");
            if !source.is_empty() {
                ref_str.push_str(&format!(" *{source}*"));
            }
            if !volume.is_empty() {
                ref_str.push_str(&format!(", vol. {volume}"));
            }
            if !pages.is_empty() {
                ref_str.push_str(&format!(", pp. {pages}"));
            }
            ref_str.push_str(&format!(", {year}."));
            if !url.is_empty() {
                ref_str.push_str(&format!(" [Online]. Available: {url}"));
            }
            (ref_str, "[1]".to_string())
        }
        _ => {
            // APA 7th default
            let mut ref_str = format!("{authors} ({year}). {title}.");
            if !source.is_empty() {
                ref_str.push_str(&format!(" *{source}*"));
                if !volume.is_empty() {
                    ref_str.push_str(&format!(", {volume}"));
                }
                if !pages.is_empty() {
                    ref_str.push_str(&format!(", {pages}"));
                }
                ref_str.push('.');
            }
            if !url.is_empty() {
                ref_str.push_str(&format!(" {url}"));
            }
            let in_text = if !pages.is_empty() {
                format!("({surname}, {year}, p. {pages})")
            } else {
                format!("({surname}, {year})")
            };
            (ref_str, in_text)
        }
    }
}

pub fn cmd_cite_json(req: &JsonVal) -> String {
    let inp = CitationInput {
        style: req.get_str("style").unwrap_or("apa").to_string(),
        authors: req.get_str("authors").unwrap_or("").to_string(),
        title: req.get_str("title").unwrap_or("").to_string(),
        year: req.get_str("year").unwrap_or("").to_string(),
        source: req.get_str("source").unwrap_or("").to_string(),
        volume: req.get_str("volume").unwrap_or("").to_string(),
        pages: req.get_str("pages").unwrap_or("").to_string(),
        url: req.get_str("url").unwrap_or("").to_string(),
    };
    let (reference, in_text) = format_citation(&inp);
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_str("reference", &reference);
    o.kv_str("inText", &in_text);
    o.obj_end();
    o.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_apa_and_mla_citations() {
        let apa = CitationInput {
            style: "apa".to_string(),
            authors: "Smith, J. A.".to_string(),
            title: "Wayland Shell Ergonomics".to_string(),
            year: "2025".to_string(),
            source: "Journal of Systems".to_string(),
            volume: "12".to_string(),
            pages: "44-59".to_string(),
            url: "https://example.org/paper".to_string(),
        };
        let (r, it) = format_citation(&apa);
        assert!(r.contains("Smith, J. A. (2025)."));
        assert!(r.contains("*Journal of Systems*, 12, 44-59."));
        assert_eq!(it, "(Smith, 2025, p. 44-59)");

        let mut mla = apa;
        mla.style = "mla".to_string();
        let (rm, im) = format_citation(&mla);
        assert!(rm.contains("vol. 12"));
        assert_eq!(im, "(Smith 44-59)");
    }
}
