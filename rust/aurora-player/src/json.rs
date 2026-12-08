use std::fmt::Write as _;

#[derive(Debug, Clone, PartialEq)]
pub enum JsonVal {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<JsonVal>),
    Obj(Vec<(String, JsonVal)>),
}

impl JsonVal {
    pub fn get(&self, key: &str) -> Option<&JsonVal> {
        match self {
            JsonVal::Obj(entries) => entries.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn get_str(&self, key: &str) -> Option<&str> {
        match self.get(key) {
            Some(JsonVal::Str(s)) => Some(s.as_str()),
            _ => None,
        }
    }

    pub fn get_bool(&self, key: &str) -> Option<bool> {
        match self.get(key) {
            Some(JsonVal::Bool(b)) => Some(*b),
            _ => None,
        }
    }

    pub fn get_u64(&self, key: &str) -> Option<u64> {
        match self.get(key) {
            Some(JsonVal::Num(n)) if n.is_finite() && *n >= 0.0 => Some(*n as u64),
            _ => None,
        }
    }

    pub fn get_i64(&self, key: &str) -> Option<i64> {
        match self.get(key) {
            Some(JsonVal::Num(n)) if n.is_finite() => Some(*n as i64),
            _ => None,
        }
    }

    pub fn as_arr(&self) -> Option<&[JsonVal]> {
        match self {
            JsonVal::Arr(a) => Some(a.as_slice()),
            _ => None,
        }
    }
}

const MAX_DEPTH: usize = 128;

pub fn parse(input: &str) -> Result<JsonVal, String> {
    let mut p = Parser {
        bytes: input.as_bytes(),
        pos: 0,
        depth: 0,
    };
    p.skip_ws();
    let v = p.parse_val()?;
    p.skip_ws();
    if p.pos != p.bytes.len() {
        return Err("Trailing characters after JSON".to_string());
    }
    Ok(v)
}

struct Parser<'a> {
    bytes: &'a [u8],
    pos: usize,
    depth: usize,
}

impl<'a> Parser<'a> {
    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.pos).copied()
    }

    fn skip_ws(&mut self) {
        while let Some(b) = self.peek() {
            if matches!(b, b' ' | b'\t' | b'\r' | b'\n') {
                self.pos += 1;
            } else {
                break;
            }
        }
    }

    fn parse_val(&mut self) -> Result<JsonVal, String> {
        if self.depth >= MAX_DEPTH {
            return Err("JSON nesting too deep".to_string());
        }
        self.skip_ws();
        let Some(b) = self.peek() else {
            return Err("Unexpected end of JSON".to_string());
        };
        match b {
            b'{' => self.parse_obj(),
            b'[' => self.parse_arr(),
            b'"' => self.parse_str().map(JsonVal::Str),
            b't' => self.consume_lit(b"true", JsonVal::Bool(true)),
            b'f' => self.consume_lit(b"false", JsonVal::Bool(false)),
            b'n' => self.consume_lit(b"null", JsonVal::Null),
            b'-' | b'0'..=b'9' => self.parse_num(),
            _ => Err("Invalid JSON token".to_string()),
        }
    }

    fn consume_lit(&mut self, lit: &[u8], val: JsonVal) -> Result<JsonVal, String> {
        if self.bytes[self.pos..].starts_with(lit) {
            self.pos += lit.len();
            Ok(val)
        } else {
            Err("Invalid JSON literal".to_string())
        }
    }

    fn parse_obj(&mut self) -> Result<JsonVal, String> {
        self.pos += 1;
        self.depth += 1;
        let mut entries = Vec::new();
        self.skip_ws();
        if self.peek() == Some(b'}') {
            self.pos += 1;
            self.depth -= 1;
            return Ok(JsonVal::Obj(entries));
        }
        loop {
            self.skip_ws();
            let key = self.parse_str()?;
            self.skip_ws();
            if self.peek() != Some(b':') {
                return Err("Expected ':' in object".to_string());
            }
            self.pos += 1;
            let val = self.parse_val()?;
            entries.push((key, val));
            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b'}') => {
                    self.pos += 1;
                    self.depth -= 1;
                    return Ok(JsonVal::Obj(entries));
                }
                _ => return Err("Expected ',' or '}' in object".to_string()),
            }
        }
    }

    fn parse_arr(&mut self) -> Result<JsonVal, String> {
        self.pos += 1;
        self.depth += 1;
        let mut items = Vec::new();
        self.skip_ws();
        if self.peek() == Some(b']') {
            self.pos += 1;
            self.depth -= 1;
            return Ok(JsonVal::Arr(items));
        }
        loop {
            let val = self.parse_val()?;
            items.push(val);
            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b']') => {
                    self.pos += 1;
                    self.depth -= 1;
                    return Ok(JsonVal::Arr(items));
                }
                _ => return Err("Expected ',' or ']' in array".to_string()),
            }
        }
    }

    fn parse_str(&mut self) -> Result<String, String> {
        if self.peek() != Some(b'"') {
            return Err("Expected '\"'".to_string());
        }
        self.pos += 1;
        let mut out = String::new();
        while self.pos < self.bytes.len() {
            let b = self.bytes[self.pos];
            if b == b'"' {
                self.pos += 1;
                return Ok(out);
            }
            if b == b'\\' {
                self.pos += 1;
                let Some(esc) = self.peek() else {
                    return Err("Unterminated escape".to_string());
                };
                self.pos += 1;
                match esc {
                    b'"' => out.push('"'),
                    b'\\' => out.push('\\'),
                    b'/' => out.push('/'),
                    b'b' => out.push('\x08'),
                    b'f' => out.push('\x0c'),
                    b'n' => out.push('\n'),
                    b'r' => out.push('\r'),
                    b't' => out.push('\t'),
                    b'u' => {
                        let cp = self.parse_hex4()?;
                        if (0xD800..=0xDBFF).contains(&cp) {
                            if self.pos + 1 < self.bytes.len()
                                && self.bytes[self.pos] == b'\\'
                                && self.bytes[self.pos + 1] == b'u'
                            {
                                self.pos += 2;
                                let lo = self.parse_hex4()?;
                                if (0xDC00..=0xDFFF).contains(&lo) {
                                    let combined = 0x10000
                                        + (((cp as u32 - 0xD800) << 10) | (lo as u32 - 0xDC00));
                                    if let Some(c) = char::from_u32(combined) {
                                        out.push(c);
                                    }
                                    continue;
                                }
                            }
                        } else if let Some(c) = char::from_u32(cp as u32) {
                            out.push(c);
                        }
                    }
                    _ => return Err("Unknown JSON escape".to_string()),
                }
            } else {
                let rest = &self.bytes[self.pos..];
                let s = std::str::from_utf8(rest).map_err(|_| "Invalid UTF-8".to_string())?;
                let mut consumed = 0;
                for c in s.chars() {
                    if c == '"' || c == '\\' {
                        break;
                    }
                    if (c as u32) < 0x20 {
                        return Err("Unescaped control char in JSON string".to_string());
                    }
                    out.push(c);
                    consumed += c.len_utf8();
                }
                self.pos += consumed;
            }
        }
        Err("Unterminated JSON string".to_string())
    }

    fn parse_hex4(&mut self) -> Result<u16, String> {
        if self.pos + 4 > self.bytes.len() {
            return Err("Short \\u escape".to_string());
        }
        let s = std::str::from_utf8(&self.bytes[self.pos..self.pos + 4])
            .map_err(|_| "Invalid hex".to_string())?;
        let val = u16::from_str_radix(s, 16).map_err(|_| "Invalid \\u hex".to_string())?;
        self.pos += 4;
        Ok(val)
    }

    fn parse_num(&mut self) -> Result<JsonVal, String> {
        let start = self.pos;
        if self.peek() == Some(b'-') {
            self.pos += 1;
        }
        while let Some(b) = self.peek() {
            if b.is_ascii_digit() || matches!(b, b'.' | b'e' | b'E' | b'+' | b'-') {
                self.pos += 1;
            } else {
                break;
            }
        }
        let s = std::str::from_utf8(&self.bytes[start..self.pos])
            .map_err(|_| "Invalid number".to_string())?;
        let n: f64 = s.parse().map_err(|_| "Invalid JSON number".to_string())?;
        Ok(JsonVal::Num(n))
    }
}

pub struct JsonOut {
    buf: String,
    need_comma: Vec<bool>,
}

impl JsonOut {
    pub fn with_capacity(cap: usize) -> Self {
        Self {
            buf: String::with_capacity(cap),
            need_comma: Vec::new(),
        }
    }

    fn before_elem(&mut self) {
        if let Some(top) = self.need_comma.last_mut() {
            if *top {
                self.buf.push(',');
            } else {
                *top = true;
            }
        }
    }

    pub fn obj_start(&mut self) {
        self.before_elem();
        self.buf.push('{');
        self.need_comma.push(false);
    }

    pub fn obj_end(&mut self) {
        self.need_comma.pop();
        self.buf.push('}');
    }

    pub fn arr_start(&mut self) {
        self.before_elem();
        self.buf.push('[');
        self.need_comma.push(false);
    }

    pub fn arr_end(&mut self) {
        self.need_comma.pop();
        self.buf.push(']');
    }

    pub fn key(&mut self, k: &str) {
        self.before_elem();
        self.push_escaped(k);
        self.buf.push(':');
        if let Some(top) = self.need_comma.last_mut() {
            *top = false;
        }
    }

    pub fn str_val(&mut self, s: &str) {
        self.before_elem();
        self.push_escaped(s);
    }

    pub fn kv_str(&mut self, k: &str, v: &str) {
        self.key(k);
        self.str_val(v);
    }

    pub fn kv_bool(&mut self, k: &str, v: bool) {
        self.key(k);
        self.before_elem();
        self.buf.push_str(if v { "true" } else { "false" });
    }

    pub fn kv_u64(&mut self, k: &str, v: u64) {
        self.key(k);
        self.before_elem();
        let _ = write!(self.buf, "{v}");
    }

    pub fn kv_i64(&mut self, k: &str, v: i64) {
        self.key(k);
        self.before_elem();
        let _ = write!(self.buf, "{v}");
    }

    pub fn kv_f64(&mut self, k: &str, v: f64) {
        self.key(k);
        self.before_elem();
        if v.is_finite() {
            let _ = write!(self.buf, "{v:.3}");
        } else {
            self.buf.push_str("0.0");
        }
    }

    pub fn finish(self) -> String {
        self.buf
    }

    fn push_escaped(&mut self, s: &str) {
        self.buf.push('"');
        for ch in s.chars() {
            match ch {
                '"' => self.buf.push_str("\\\""),
                '\\' => self.buf.push_str("\\\\"),
                '\n' => self.buf.push_str("\\n"),
                '\r' => self.buf.push_str("\\r"),
                '\t' => self.buf.push_str("\\t"),
                '\x08' => self.buf.push_str("\\b"),
                '\x0c' => self.buf.push_str("\\f"),
                c if (c as u32) < 0x20 => {
                    let _ = write!(self.buf, "\\u{:04x}", c as u32);
                }
                c => self.buf.push(c),
            }
        }
        self.buf.push('"');
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_parse_and_serialize() {
        let mut valid = JsonOut::with_capacity(128);
        valid.obj_start();
        valid.kv_str("title", "Lecture \"01\"\nIntro");
        valid.kv_bool("ok", true);
        valid.kv_u64("ms", 12500);
        valid.kv_i64("offset", -500);
        valid.kv_f64("fps", 29.97);
        valid.key("tags");
        valid.arr_start();
        valid.str_val("cs101");
        valid.arr_end();
        valid.obj_end();

        let txt = valid.finish();
        let parsed = parse(&txt).expect("valid JSON");
        assert_eq!(parsed.get_str("title"), Some("Lecture \"01\"\nIntro"));
        assert_eq!(parsed.get_bool("ok"), Some(true));
        assert_eq!(parsed.get_u64("ms"), Some(12500));
        assert_eq!(parsed.get_i64("offset"), Some(-500));
        assert!(matches!(parsed.get("fps"), Some(JsonVal::Num(n)) if (*n - 29.97).abs() < 0.01));
        assert_eq!(
            parsed.get("tags").and_then(|v| v.as_arr()).map(|a| a.len()),
            Some(1)
        );
    }
}
