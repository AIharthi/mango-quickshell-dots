use crate::json::JsonOut;

pub struct CalcCard {
    pub title: String,
    pub sub: String,
    pub copy_val: String,
    pub icon: String,
}

#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Num(f64),
    Ident(String),
    Plus,
    Minus,
    Star,
    Slash,
    Percent,
    Pow,
    Amp,
    Pipe,
    Tilde,
    Shl,
    Shr,
    LParen,
    RParen,
    Comma,
    Bang,
}

fn tokenize(s: &str) -> Result<Vec<Tok>, String> {
    let b = s.as_bytes();
    let mut i = 0usize;
    let mut out = Vec::new();
    while i < b.len() {
        if b[i].is_ascii_whitespace() {
            i += 1;
            continue;
        }
        if b[i].is_ascii_digit() || (b[i] == b'.' && b.get(i + 1).is_some_and(u8::is_ascii_digit)) {
            if b[i] == b'0' && matches!(b.get(i + 1), Some(b'x' | b'X')) {
                i += 2;
                let mut clean = String::new();
                while i < b.len() && (b[i].is_ascii_hexdigit() || b[i] == b'_') {
                    if b[i] != b'_' {
                        clean.push(b[i] as char);
                    }
                    i += 1;
                }
                if clean.is_empty() {
                    return Err("Invalid hex literal".to_string());
                }
                let val = i64::from_str_radix(&clean, 16).map_err(|_| "Hex overflow")?;
                out.push(Tok::Num(val as f64));
                continue;
            }
            if b[i] == b'0' && matches!(b.get(i + 1), Some(b'b' | b'B')) {
                i += 2;
                let mut clean = String::new();
                while i < b.len() && matches!(b[i], b'0' | b'1' | b'_') {
                    if b[i] != b'_' {
                        clean.push(b[i] as char);
                    }
                    i += 1;
                }
                if clean.is_empty() {
                    return Err("Invalid binary literal".to_string());
                }
                let val = i64::from_str_radix(&clean, 2).map_err(|_| "Binary overflow")?;
                out.push(Tok::Num(val as f64));
                continue;
            }
            if b[i] == b'0' && matches!(b.get(i + 1), Some(b'o' | b'O')) {
                i += 2;
                let mut clean = String::new();
                while i < b.len() && (matches!(b[i], b'0'..=b'7') || b[i] == b'_') {
                    if b[i] != b'_' {
                        clean.push(b[i] as char);
                    }
                    i += 1;
                }
                if clean.is_empty() {
                    return Err("Invalid octal literal".to_string());
                }
                let val = i64::from_str_radix(&clean, 8).map_err(|_| "Octal overflow")?;
                out.push(Tok::Num(val as f64));
                continue;
            }
            let mut clean = String::new();
            let mut saw_dot = false;
            while i < b.len() {
                if b[i].is_ascii_digit() {
                    clean.push(b[i] as char);
                    i += 1;
                } else if b[i] == b'_' {
                    i += 1;
                } else if b[i] == b'.' && !saw_dot {
                    saw_dot = true;
                    clean.push('.');
                    i += 1;
                } else {
                    break;
                }
            }
            // Optional scientific exponent e.g. 1e-5 or 2.5E+3
            if matches!(b.get(i), Some(b'e' | b'E')) {
                let exp_has_digits = match b.get(i + 1) {
                    Some(c) if c.is_ascii_digit() => true,
                    Some(b'+' | b'-') => b.get(i + 2).is_some_and(u8::is_ascii_digit),
                    _ => false,
                };
                if exp_has_digits {
                    clean.push('e');
                    i += 1;
                    if matches!(b.get(i), Some(b'+' | b'-')) {
                        clean.push(b[i] as char);
                        i += 1;
                    }
                    while i < b.len() && (b[i].is_ascii_digit() || b[i] == b'_') {
                        if b[i] != b'_' {
                            clean.push(b[i] as char);
                        }
                        i += 1;
                    }
                }
            }
            let val: f64 = clean.parse().map_err(|_| "Invalid number")?;
            out.push(Tok::Num(val));
            continue;
        }
        if b[i].is_ascii_alphabetic() || b[i] == b'_' {
            let start = i;
            while i < b.len() && (b[i].is_ascii_alphanumeric() || b[i] == b'_') {
                i += 1;
            }
            out.push(Tok::Ident(s[start..i].to_ascii_lowercase()));
            continue;
        }
        match b[i] {
            b'+' => {
                out.push(Tok::Plus);
                i += 1;
            }
            b'-' => {
                out.push(Tok::Minus);
                i += 1;
            }
            b'*' => {
                if b.get(i + 1) == Some(&b'*') {
                    out.push(Tok::Pow);
                    i += 2;
                } else {
                    out.push(Tok::Star);
                    i += 1;
                }
            }
            b'/' => {
                out.push(Tok::Slash);
                i += 1;
            }
            b'%' => {
                out.push(Tok::Percent);
                i += 1;
            }
            b'^' => {
                out.push(Tok::Pow);
                i += 1;
            }
            b'&' => {
                out.push(Tok::Amp);
                i += 1;
            }
            b'|' => {
                out.push(Tok::Pipe);
                i += 1;
            }
            b'~' => {
                out.push(Tok::Tilde);
                i += 1;
            }
            b'<' if b.get(i + 1) == Some(&b'<') => {
                out.push(Tok::Shl);
                i += 2;
            }
            b'>' if b.get(i + 1) == Some(&b'>') => {
                out.push(Tok::Shr);
                i += 2;
            }
            b'(' => {
                out.push(Tok::LParen);
                i += 1;
            }
            b')' => {
                out.push(Tok::RParen);
                i += 1;
            }
            b',' => {
                out.push(Tok::Comma);
                i += 1;
            }
            b'!' => {
                out.push(Tok::Bang);
                i += 1;
            }
            _ => return Err("Unexpected symbol".to_string()),
        }
    }
    Ok(out)
}

struct ExprParser {
    toks: Vec<Tok>,
    pos: usize,
    depth: usize,
}

impl ExprParser {
    fn peek(&self) -> Option<&Tok> {
        self.toks.get(self.pos)
    }

    fn next(&mut self) -> Option<Tok> {
        let t = self.toks.get(self.pos).cloned()?;
        self.pos += 1;
        Some(t)
    }

    fn eval_bit_or(&mut self) -> Result<f64, String> {
        let mut lhs = self.eval_bit_and()?;
        while self.peek() == Some(&Tok::Pipe) {
            self.next();
            let rhs = self.eval_bit_and()?;
            lhs = ((lhs as i64) | (rhs as i64)) as f64;
        }
        Ok(lhs)
    }

    fn eval_bit_and(&mut self) -> Result<f64, String> {
        let mut lhs = self.eval_shift()?;
        while self.peek() == Some(&Tok::Amp) {
            self.next();
            let rhs = self.eval_shift()?;
            lhs = ((lhs as i64) & (rhs as i64)) as f64;
        }
        Ok(lhs)
    }

    fn eval_shift(&mut self) -> Result<f64, String> {
        let mut lhs = self.eval_add()?;
        loop {
            match self.peek() {
                Some(Tok::Shl) => {
                    self.next();
                    let rhs = (self.eval_add()? as i64).clamp(0, 63) as u32;
                    lhs = ((lhs as i64).wrapping_shl(rhs)) as f64;
                }
                Some(Tok::Shr) => {
                    self.next();
                    let rhs = (self.eval_add()? as i64).clamp(0, 63) as u32;
                    lhs = ((lhs as i64).wrapping_shr(rhs)) as f64;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    fn eval_add(&mut self) -> Result<f64, String> {
        let mut lhs = self.eval_mul()?;
        loop {
            match self.peek() {
                Some(Tok::Plus) => {
                    self.next();
                    lhs += self.eval_mul()?;
                }
                Some(Tok::Minus) => {
                    self.next();
                    lhs -= self.eval_mul()?;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    fn eval_mul(&mut self) -> Result<f64, String> {
        let mut lhs = self.eval_unary()?;
        loop {
            match self.peek() {
                Some(Tok::Star) => {
                    self.next();
                    lhs *= self.eval_unary()?;
                }
                Some(Tok::Slash) => {
                    self.next();
                    let rhs = self.eval_unary()?;
                    lhs /= rhs;
                }
                Some(Tok::Percent) => {
                    self.next();
                    let rhs = self.eval_unary()?;
                    lhs %= rhs;
                }
                _ => break,
            }
        }
        Ok(lhs)
    }

    fn eval_pow(&mut self) -> Result<f64, String> {
        let base = self.eval_postfix()?;
        if self.peek() == Some(&Tok::Pow) {
            self.next();
            let exp = self.eval_unary()?;
            Ok(base.powf(exp))
        } else {
            Ok(base)
        }
    }

    fn eval_unary(&mut self) -> Result<f64, String> {
        if self.depth > 64 {
            return Err("Expression too deeply nested".to_string());
        }
        self.depth += 1;
        let res = match self.peek() {
            Some(Tok::Plus) => {
                self.next();
                self.eval_unary()
            }
            Some(Tok::Minus) => {
                self.next();
                self.eval_unary().map(|v| -v)
            }
            Some(Tok::Tilde) => {
                self.next();
                self.eval_unary().map(|v| (!(v as i64)) as f64)
            }
            _ => self.eval_pow(),
        };
        self.depth -= 1;
        res
    }

    fn eval_postfix(&mut self) -> Result<f64, String> {
        let mut val = self.eval_primary()?;
        while self.peek() == Some(&Tok::Bang) {
            self.next();
            if !val.is_finite() || val < 0.0 || val > 20.0 || (val - val.round()).abs() > 1e-9 {
                return Err("Factorial requires integer 0..=20".to_string());
            }
            let n = val.round() as u64;
            let mut acc = 1u64;
            for k in 2..=n {
                acc = acc.saturating_mul(k);
            }
            val = acc as f64;
        }
        Ok(val)
    }

    fn eval_primary(&mut self) -> Result<f64, String> {
        match self.next() {
            Some(Tok::Num(n)) => Ok(n),
            Some(Tok::LParen) => {
                let v = self.eval_bit_or()?;
                if self.next() != Some(Tok::RParen) {
                    return Err("Missing ')'".to_string());
                }
                Ok(v)
            }
            Some(Tok::Ident(name)) => {
                if self.peek() == Some(&Tok::LParen) {
                    self.next();
                    let mut args = Vec::new();
                    if self.peek() != Some(&Tok::RParen) {
                        loop {
                            args.push(self.eval_bit_or()?);
                            match self.peek() {
                                Some(Tok::Comma) => {
                                    self.next();
                                }
                                Some(Tok::RParen) => break,
                                _ => return Err("Expected ',' or ')'".to_string()),
                            }
                        }
                    }
                    self.next();
                    apply_fn(&name, &args)
                } else {
                    match name.as_str() {
                        "pi" => Ok(std::f64::consts::PI),
                        "tau" => Ok(std::f64::consts::TAU),
                        "e" => Ok(std::f64::consts::E),
                        _ => Err(format!("Unknown identifier '{name}'")),
                    }
                }
            }
            _ => Err("Unexpected token".to_string()),
        }
    }
}

fn apply_fn(name: &str, args: &[f64]) -> Result<f64, String> {
    match (name, args) {
        ("sqrt", [a]) => Ok(a.sqrt()),
        ("cbrt", [a]) => Ok(a.cbrt()),
        ("sin", [a]) => Ok(a.sin()),
        ("cos", [a]) => Ok(a.cos()),
        ("tan", [a]) => Ok(a.tan()),
        ("asin", [a]) => Ok(a.asin()),
        ("acos", [a]) => Ok(a.acos()),
        ("atan", [a]) => Ok(a.atan()),
        ("atan2", [y, x]) => Ok(y.atan2(*x)),
        ("deg", [a]) => Ok(a.to_degrees()),
        ("rad", [a]) => Ok(a.to_radians()),
        ("abs", [a]) => Ok(a.abs()),
        ("round", [a]) => Ok(a.round()),
        ("floor", [a]) => Ok(a.floor()),
        ("ceil", [a]) => Ok(a.ceil()),
        ("log" | "ln", [a]) => Ok(a.ln()),
        ("log2", [a]) => Ok(a.log2()),
        ("log10", [a]) => Ok(a.log10()),
        ("exp", [a]) => Ok(a.exp()),
        ("pow", [a, b]) => Ok(a.powf(*b)),
        ("xor" | "bxor", [a, b]) => Ok(((*a as i64) ^ (*b as i64)) as f64),
        ("sum", xs) if !xs.is_empty() => Ok(xs.iter().sum()),
        ("avg" | "mean", xs) if !xs.is_empty() => Ok(xs.iter().sum::<f64>() / (xs.len() as f64)),
        ("min", xs) if !xs.is_empty() => Ok(xs.iter().copied().fold(f64::INFINITY, f64::min)),
        ("max", xs) if !xs.is_empty() => Ok(xs.iter().copied().fold(f64::NEG_INFINITY, f64::max)),
        _ => Err(format!("Unknown function '{name}'")),
    }
}

fn eval_math(raw: &str) -> Option<f64> {
    let toks = tokenize(raw).ok()?;
    if toks.is_empty() {
        return None;
    }
    let mut p = ExprParser {
        toks,
        pos: 0,
        depth: 0,
    };
    let val = p.eval_bit_or().ok()?;
    if p.pos != p.toks.len() || !val.is_finite() {
        return None;
    }
    Some(val)
}

fn format_num(val: f64) -> String {
    if (val - val.round()).abs() < 1e-11 && val.abs() < 1e15 {
        return format!("{}", val.round() as i64);
    }
    let s = format!("{val:.6}");
    let trimmed = s.trim_end_matches('0').trim_end_matches('.');
    trimmed.to_string()
}

fn distance_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "mm" => Some((0.001, "mm")),
        "cm" => Some((0.01, "cm")),
        "m" | "meter" | "meters" => Some((1.0, "m")),
        "km" => Some((1000.0, "km")),
        "in" | "inch" | "inches" => Some((0.0254, "in")),
        "ft" | "foot" | "feet" => Some((0.3048, "ft")),
        "yd" | "yard" | "yards" => Some((0.9144, "yd")),
        "mi" | "mile" | "miles" => Some((1609.344, "mi")),
        _ => None,
    }
}

fn mass_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "mg" => Some((0.001, "mg")),
        "g" => Some((1.0, "g")),
        "kg" => Some((1000.0, "kg")),
        "oz" => Some((28.349523125, "oz")),
        "lb" | "lbs" => Some((453.59237, "lb")),
        _ => None,
    }
}

fn data_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "b" | "byte" | "bytes" => Some((1.0, "B")),
        "kb" => Some((1_000.0, "KB")),
        "mb" => Some((1_000_000.0, "MB")),
        "gb" => Some((1_000_000_000.0, "GB")),
        "tb" => Some((1_000_000_000_000.0, "TB")),
        "kib" => Some((1024.0, "KiB")),
        "mib" => Some((1024.0 * 1024.0, "MiB")),
        "gib" => Some((1024.0 * 1024.0 * 1024.0, "GiB")),
        "tib" => Some((1024.0 * 1024.0 * 1024.0 * 1024.0, "TiB")),
        _ => None,
    }
}

fn time_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "ms" => Some((0.001, "ms")),
        "s" | "sec" | "secs" => Some((1.0, "s")),
        "min" | "mins" => Some((60.0, "min")),
        "h" | "hr" | "hrs" | "hour" | "hours" => Some((3600.0, "h")),
        "d" | "day" | "days" => Some((86400.0, "d")),
        _ => None,
    }
}

fn temp_unit(u: &str) -> Option<&'static str> {
    match u {
        "c" | "celsius" => Some("C"),
        "f" | "fahrenheit" => Some("F"),
        "k" | "kelvin" => Some("K"),
        _ => None,
    }
}

fn speed_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "m/s" | "mps" => Some((1.0, "m/s")),
        "km/h" | "kmh" | "kph" => Some((1.0 / 3.6, "km/h")),
        "mph" => Some((0.44704, "mph")),
        "kn" | "kt" | "kts" | "knot" | "knots" => Some((0.5144444444, "kn")),
        _ => None,
    }
}

fn volume_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "ml" => Some((1.0, "ml")),
        "l" | "liter" | "liters" | "litre" | "litres" => Some((1000.0, "L")),
        "floz" => Some((29.5735295625, "fl oz")),
        "cup" | "cups" => Some((236.5882365, "cup")),
        "pt" | "pint" | "pints" => Some((473.176473, "pt")),
        "qt" | "quart" | "quarts" => Some((946.352946, "qt")),
        "gal" | "gallon" | "gallons" => Some((3785.411784, "gal")),
        _ => None,
    }
}

fn area_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "mm2" | "sqmm" => Some((1e-6, "mm²")),
        "cm2" | "sqcm" => Some((1e-4, "cm²")),
        "m2" | "sqm" => Some((1.0, "m²")),
        "km2" | "sqkm" => Some((1e6, "km²")),
        "in2" | "sqin" => Some((0.00064516, "in²")),
        "ft2" | "sqft" => Some((0.09290304, "ft²")),
        "acre" | "acres" => Some((4046.8564224, "acres")),
        "ha" | "hectare" | "hectares" => Some((10_000.0, "ha")),
        _ => None,
    }
}

fn css_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "px" => Some((1.0, "px")),
        "rem" => Some((16.0, "rem")),
        "em" => Some((16.0, "em")),
        "pt" => Some((96.0 / 72.0, "pt")),
        _ => None,
    }
}

fn rate_factor(u: &str) -> Option<(f64, &'static str)> {
    match u {
        "bps" => Some((0.125, "bps")),
        "kbps" => Some((125.0, "Kbps")),
        "mbps" => Some((125_000.0, "Mbps")),
        "gbps" => Some((125_000_000.0, "Gbps")),
        "b/s" => Some((1.0, "B/s")),
        "kb/s" => Some((1_000.0, "KB/s")),
        "mb/s" => Some((1_000_000.0, "MB/s")),
        "gb/s" => Some((1_000_000_000.0, "GB/s")),
        _ => None,
    }
}

fn is_known_unit(u: &str) -> bool {
    temp_unit(u).is_some()
        || distance_factor(u).is_some()
        || mass_factor(u).is_some()
        || data_factor(u).is_some()
        || time_factor(u).is_some()
        || speed_factor(u).is_some()
        || volume_factor(u).is_some()
        || area_factor(u).is_some()
        || css_factor(u).is_some()
        || rate_factor(u).is_some()
}

fn split_expr_and_unit(lhs: &str) -> Option<(&str, &str)> {
    let trimmed = lhs.trim();
    if let Some((expr, cand)) = trimmed.rsplit_once(char::is_whitespace) {
        let u = cand.trim();
        if is_known_unit(u) && !expr.trim().is_empty() {
            return Some((expr.trim(), u));
        }
    }
    // Also support compact forms like "100km/h" or "100m2" by picking longest matching unit suffix
    let mut best: Option<(&str, &str)> = None;
    for (idx, _) in trimmed.char_indices() {
        let cand = &trimmed[idx..];
        if cand.is_empty() || cand.contains(char::is_whitespace) {
            continue;
        }
        let expr_part = trimmed[..idx].trim();
        if expr_part.is_empty() {
            continue;
        }
        let prev = expr_part.chars().last().unwrap_or('\0');
        if !(prev.is_ascii_digit() || prev == ')' || prev == '.') {
            continue;
        }
        if is_known_unit(cand) && best.is_none_or(|(_, bu)| cand.len() > bu.len()) {
            best = Some((expr_part, cand));
        }
    }
    best
}

fn try_percentage_or_base(s: &str) -> Option<Vec<CalcCard>> {
    let low = s.trim().to_ascii_lowercase();
    // "15% of 240"
    if let Some((pct_part, base_part)) = low.split_once("% of ") {
        let p = eval_math(pct_part.trim())?;
        let base = eval_math(base_part.trim())?;
        let res = base * p / 100.0;
        let fmt = format_num(res);
        return Some(vec![CalcCard {
            title: fmt.clone(),
            sub: format!("{}% of {} · Enter to copy", format_num(p), format_num(base)),
            copy_val: fmt,
            icon: "󰪚".to_string(),
        }]);
    }
    // "200 + 15%" or "200 - 15%" (pick rightmost +/- so "100 + 50 - 10%" = 135)
    if let Some(without_pct) = low.strip_suffix('%') {
        let body = without_pct.trim();
        let best_op = match (body.rfind('+'), body.rfind('-')) {
            (Some(pi), Some(mi)) => {
                if pi > mi {
                    Some(('+', 1.0_f64, pi))
                } else {
                    Some(('-', -1.0_f64, mi))
                }
            }
            (Some(pi), None) => Some(('+', 1.0_f64, pi)),
            (None, Some(mi)) => Some(('-', -1.0_f64, mi)),
            (None, None) => None,
        };
        if let Some((op, sign, idx)) = best_op {
            let a = &body[..idx];
            let b = &body[idx + 1..];
            if !a.trim().is_empty() && !b.trim().is_empty() {
                if let (Some(base), Some(pct)) = (eval_math(a), eval_math(b)) {
                    let res = base * (1.0 + sign * pct / 100.0);
                    let fmt = format_num(res);
                    return Some(vec![CalcCard {
                        title: fmt.clone(),
                        sub: format!(
                            "{} {} {}% · Enter to copy",
                            format_num(base),
                            op,
                            format_num(pct)
                        ),
                        copy_val: fmt,
                        icon: "󰪚".to_string(),
                    }]);
                }
            }
        }
    }
    // Explicit base & epoch conversions: "255 to hex", "0xff to dec", "1700000000 to date"
    let (lhs_raw, target_raw) = if let Some((a, b)) = low.rsplit_once(" to ") {
        (a.trim(), b.trim())
    } else if let Some((a, b)) = low.rsplit_once(" in ") {
        (a.trim(), b.trim())
    } else {
        return None;
    };
    if matches!(
        target_raw,
        "hex" | "bin" | "binary" | "oct" | "octal" | "dec" | "decimal" | "date" | "iso"
    ) {
        let val = eval_math(lhs_raw)?;
        if (val - val.round()).abs() < 1e-9 && val.abs() <= 9_007_199_254_740_991.0 {
            let iv = val.round() as i64;
            let (out, desc) = match target_raw {
                "hex" => (
                    if iv < 0 {
                        format!("-0x{:X}", iv.unsigned_abs())
                    } else {
                        format!("0x{:X}", iv)
                    },
                    "Hexadecimal",
                ),
                "bin" | "binary" => (
                    if iv < 0 {
                        format!("-0b{:b}", iv.unsigned_abs())
                    } else {
                        format!("0b{:b}", iv)
                    },
                    "Binary",
                ),
                "oct" | "octal" => (
                    if iv < 0 {
                        format!("-0o{:o}", iv.unsigned_abs())
                    } else {
                        format!("0o{:o}", iv)
                    },
                    "Octal",
                ),
                "dec" | "decimal" => (format!("{iv}"), "Decimal"),
                "date" | "iso" => (
                    format!("{}Z", crate::util::unix_secs_to_iso(iv)),
                    "UTC ISO-8601 Date",
                ),
                _ => return None,
            };
            return Some(vec![CalcCard {
                title: out.clone(),
                sub: format!("{desc} · Enter to copy"),
                copy_val: out,
                icon: "󰅪".to_string(),
            }]);
        }
    }
    None
}

fn try_unit_conversion(s: &str) -> Option<Vec<CalcCard>> {
    let low = s.trim().to_ascii_lowercase();
    let (lhs_raw, to_unit_raw) = if let Some((a, b)) = low.rsplit_once(" to ") {
        (a.trim(), b.trim())
    } else if let Some((a, b)) = low.rsplit_once(" in ") {
        (a.trim(), b.trim())
    } else {
        return None;
    };
    if to_unit_raw.is_empty()
        || !to_unit_raw
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '/')
    {
        return None;
    }

    let (val_expr, from_unit_raw) = split_expr_and_unit(lhs_raw)?;
    let val = eval_math(val_expr)?;

    if let (Some(f), Some(t)) = (temp_unit(from_unit_raw), temp_unit(to_unit_raw)) {
        let c = match f {
            "C" => val,
            "F" => (val - 32.0) * 5.0 / 9.0,
            "K" => val - 273.15,
            _ => return None,
        };
        let res = match t {
            "C" => c,
            "F" => c * 9.0 / 5.0 + 32.0,
            "K" => c + 273.15,
            _ => return None,
        };
        let label = format!("{} °{t}", format_num(res));
        return Some(vec![CalcCard {
            title: label.clone(),
            sub: format!("{} °{f} -> °{t} · Enter to copy", format_num(val)),
            copy_val: label,
            icon: "󰔏".to_string(),
        }]);
    }

    let pairs = [
        distance_factor(from_unit_raw).zip(distance_factor(to_unit_raw)),
        mass_factor(from_unit_raw).zip(mass_factor(to_unit_raw)),
        data_factor(from_unit_raw).zip(data_factor(to_unit_raw)),
        time_factor(from_unit_raw).zip(time_factor(to_unit_raw)),
        speed_factor(from_unit_raw).zip(speed_factor(to_unit_raw)),
        volume_factor(from_unit_raw).zip(volume_factor(to_unit_raw)),
        area_factor(from_unit_raw).zip(area_factor(to_unit_raw)),
        css_factor(from_unit_raw).zip(css_factor(to_unit_raw)),
        rate_factor(from_unit_raw).zip(rate_factor(to_unit_raw)),
    ];
    if let Some(((fk, fnm), (tk, tnm))) = pairs.into_iter().flatten().next() {
        let out_val = val * fk / tk;
        let label = format!("{} {tnm}", format_num(out_val));
        return Some(vec![CalcCard {
            title: label.clone(),
            sub: format!("{} {fnm} -> {tnm} · Enter to copy", format_num(val)),
            copy_val: label,
            icon: "󰪚".to_string(),
        }]);
    }

    None
}

fn srgb_to_linear(c: f64) -> f64 {
    if c <= 0.03928 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

fn wcag_luminance(r: u8, g: u8, b: u8) -> f64 {
    0.2126 * srgb_to_linear(f64::from(r) / 255.0)
        + 0.7152 * srgb_to_linear(f64::from(g) / 255.0)
        + 0.0722 * srgb_to_linear(f64::from(b) / 255.0)
}

fn wcag_contrast(a: (u8, u8, u8), b: (u8, u8, u8)) -> f64 {
    let la = wcag_luminance(a.0, a.1, a.2);
    let lb = wcag_luminance(b.0, b.1, b.2);
    let (hi, lo) = if la >= lb { (la, lb) } else { (lb, la) };
    (hi + 0.05) / (lo + 0.05)
}

fn parse_hsl_triplet(inner: &str) -> Option<(u8, u8, u8)> {
    let parts: Vec<&str> = inner.split(',').map(str::trim).collect();
    if parts.len() != 3 {
        return None;
    }
    let raw_h = parts[0]
        .trim_end_matches("deg")
        .trim()
        .parse::<f64>()
        .ok()?;
    let raw_s = parts[1].trim_end_matches('%').trim().parse::<f64>().ok()?;
    let raw_l = parts[2].trim_end_matches('%').trim().parse::<f64>().ok()?;
    if !raw_h.is_finite() || !raw_s.is_finite() || !raw_l.is_finite() {
        return None;
    }
    let h = raw_h.rem_euclid(360.0);
    let s = (raw_s / 100.0).clamp(0.0, 1.0);
    let l = (raw_l / 100.0).clamp(0.0, 1.0);
    let c = (1.0 - (2.0 * l - 1.0).abs()) * s;
    let x = c * (1.0 - ((h / 60.0) % 2.0 - 1.0).abs());
    let m = l - c / 2.0;
    let (r1, g1, b1) = match (h / 60.0).floor() as i32 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    Some((
        ((r1 + m) * 255.0).round().clamp(0.0, 255.0) as u8,
        ((g1 + m) * 255.0).round().clamp(0.0, 255.0) as u8,
        ((b1 + m) * 255.0).round().clamp(0.0, 255.0) as u8,
    ))
}

fn split_balanced_tokens(rest: &str) -> Vec<&str> {
    let mut tokens = Vec::new();
    let mut depth = 0usize;
    let mut start: Option<usize> = None;
    for (idx, ch) in rest.char_indices() {
        match ch {
            '(' => {
                if start.is_none() {
                    start = Some(idx);
                }
                depth += 1;
            }
            ')' => {
                depth = depth.saturating_sub(1);
            }
            c if c.is_whitespace() && depth == 0 => {
                if let Some(st) = start.take() {
                    tokens.push(&rest[st..idx]);
                }
            }
            _ => {
                if start.is_none() {
                    start = Some(idx);
                }
            }
        }
    }
    if let Some(st) = start {
        tokens.push(&rest[st..]);
    }
    tokens
}

fn parse_color_token(trimmed: &str) -> Option<(u8, u8, u8, Option<u8>)> {
    if let Some(hex) = trimmed.strip_prefix('#') {
        if (hex.len() == 6 || hex.len() == 8) && hex.bytes().all(|c| c.is_ascii_hexdigit()) {
            let rv = u8::from_str_radix(&hex[0..2], 16).ok()?;
            let gv = u8::from_str_radix(&hex[2..4], 16).ok()?;
            let bv = u8::from_str_radix(&hex[4..6], 16).ok()?;
            let av = if hex.len() == 8 {
                Some(u8::from_str_radix(&hex[6..8], 16).ok()?)
            } else {
                None
            };
            return Some((rv, gv, bv, av));
        }
        if hex.len() == 3 && hex.bytes().all(|c| c.is_ascii_hexdigit()) {
            let rv = u8::from_str_radix(&hex[0..1], 16).ok()? * 17;
            let gv = u8::from_str_radix(&hex[1..2], 16).ok()? * 17;
            let bv = u8::from_str_radix(&hex[2..3], 16).ok()? * 17;
            return Some((rv, gv, bv, None));
        }
        return None;
    }
    let low = trimmed.to_ascii_lowercase();
    if let Some(inner) = low.strip_prefix("rgb(").and_then(|x| x.strip_suffix(')')) {
        let parts: Vec<&str> = inner.split(',').map(str::trim).collect();
        if parts.len() != 3 {
            return None;
        }
        return Some((
            parts[0].parse::<u8>().ok()?,
            parts[1].parse::<u8>().ok()?,
            parts[2].parse::<u8>().ok()?,
            None,
        ));
    }
    if let Some(inner) = low.strip_prefix("hsl(").and_then(|x| x.strip_suffix(')')) {
        let (r, g, b) = parse_hsl_triplet(inner)?;
        return Some((r, g, b, None));
    }
    None
}

fn try_color_inspect(s: &str) -> Option<Vec<CalcCard>> {
    let trimmed = s.trim();
    if trimmed
        .get(..9)
        .is_some_and(|p| p.eq_ignore_ascii_case("contrast "))
    {
        let rest = &trimmed[9..];
        let toks = split_balanced_tokens(rest);
        if toks.len() == 2 {
            let (r1, g1, b1, _) = parse_color_token(toks[0])?;
            let (r2, g2, b2, _) = parse_color_token(toks[1])?;
            let ratio = wcag_contrast((r1, g1, b1), (r2, g2, b2));
            let grade = if ratio >= 7.0 {
                "AAA"
            } else if ratio >= 4.5 {
                "AA"
            } else if ratio >= 3.0 {
                "AA Large"
            } else {
                "Fail"
            };
            let title = format!("{ratio:.2}:1 · {grade}");
            return Some(vec![CalcCard {
                title: title.clone(),
                sub: format!("WCAG Contrast {} vs {} · Enter to copy", toks[0], toks[1]),
                copy_val: format!("{ratio:.2}"),
                icon: "󰏘".to_string(),
            }]);
        }
    }

    let (r, g, b, alpha) = parse_color_token(trimmed)?;

    let hex_str = match alpha {
        Some(a) => format!("#{r:02x}{g:02x}{b:02x}{a:02x}"),
        None => format!("#{r:02x}{g:02x}{b:02x}"),
    };
    let rgb_str = match alpha {
        Some(a) => format!("rgba({r}, {g}, {b}, {:.2})", f64::from(a) / 255.0),
        None => format!("rgb({r}, {g}, {b})"),
    };
    let rf = f64::from(r) / 255.0;
    let gf = f64::from(g) / 255.0;
    let bf = f64::from(b) / 255.0;
    let max = rf.max(gf).max(bf);
    let min = rf.min(gf).min(bf);
    let l = (max + min) / 2.0;
    let d = max - min;
    let (h, sat) = if d == 0.0 {
        (0.0, 0.0)
    } else {
        let sat = if l > 0.5 {
            d / (2.0 - max - min)
        } else {
            d / (max + min)
        };
        let mut hue = if max == rf {
            (gf - bf) / d + if gf < bf { 6.0 } else { 0.0 }
        } else if max == gf {
            (bf - rf) / d + 2.0
        } else {
            (rf - gf) / d + 4.0
        };
        hue /= 6.0;
        (hue * 360.0, sat * 100.0)
    };
    let hsl_str = format!(
        "hsl({}, {}%, {}%)",
        h.round() as u32,
        sat.round() as u32,
        (l * 100.0).round() as u32
    );
    let rel_lum = wcag_luminance(r, g, b);
    let cw = wcag_contrast((r, g, b), (255, 255, 255));
    let cb = wcag_contrast((r, g, b), (0, 0, 0));

    Some(vec![
        CalcCard {
            title: hex_str.clone(),
            sub: format!(
                "WCAG Lum {:.0}% · vs White {cw:.1}:1 · vs Black {cb:.1}:1",
                rel_lum * 100.0
            ),
            copy_val: hex_str,
            icon: "󰏘".to_string(),
        },
        CalcCard {
            title: rgb_str.clone(),
            sub: "RGB · Enter to copy".to_string(),
            copy_val: rgb_str,
            icon: "󰏘".to_string(),
        },
        CalcCard {
            title: hsl_str.clone(),
            sub: "HSL · Enter to copy".to_string(),
            copy_val: hsl_str,
            icon: "󰏘".to_string(),
        },
    ])
}

pub fn evaluate(raw: &str) -> Vec<CalcCard> {
    let s = raw.trim();
    if s.is_empty() || s.len() > 160 {
        return Vec::new();
    }
    if let Some(cards) = try_color_inspect(s) {
        return cards;
    }
    if let Some(cards) = try_percentage_or_base(s) {
        return cards;
    }
    if let Some(cards) = try_unit_conversion(s) {
        return cards;
    }
    let Some(val) = eval_math(s) else {
        return Vec::new();
    };
    let rounded = format_num(val);
    let mut cards = vec![CalcCard {
        title: rounded.clone(),
        sub: "Result · Enter to copy".to_string(),
        copy_val: rounded,
        icon: "󰪚".to_string(),
    }];
    if (val - val.round()).abs() < 1e-9 && val.abs() <= 9_007_199_254_740_991.0 {
        let iv = val.round() as i64;
        let hex_str = if iv < 0 {
            format!("-0x{:X}", iv.unsigned_abs())
        } else {
            format!("0x{:X}", iv)
        };
        cards.push(CalcCard {
            title: hex_str.clone(),
            sub: "Hexadecimal".to_string(),
            copy_val: hex_str,
            icon: "󰅪".to_string(),
        });
        let bin_str = if iv < 0 && iv >= i64::from(i32::MIN) {
            format!("0b{:b}", (iv as i32) as u32)
        } else {
            format!("0b{:b}", iv as u64)
        };
        cards.push(CalcCard {
            title: bin_str.clone(),
            sub: if iv >= 0 && iv <= i64::from(u32::MAX) {
                "Binary".to_string()
            } else if iv < 0 && iv >= i64::from(i32::MIN) {
                "Binary (32-bit)".to_string()
            } else {
                "Binary (64-bit)".to_string()
            },
            copy_val: bin_str,
            icon: "󰌋".to_string(),
        });
        let oct_str = if iv < 0 {
            format!("-0o{:o}", iv.unsigned_abs())
        } else {
            format!("0o{:o}", iv)
        };
        cards.push(CalcCard {
            title: oct_str.clone(),
            sub: "Octal".to_string(),
            copy_val: oct_str,
            icon: "󰅪".to_string(),
        });
    }
    cards
}

pub fn cmd_calc(args: &[String]) {
    let query = args.join(" ");
    let cards = evaluate(&query);
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_bool("ok", !cards.is_empty());
    o.key("cards");
    o.arr_start();
    for c in cards {
        o.obj_start();
        o.kv_str("title", &c.title);
        o.kv_str("sub", &c.sub);
        o.kv_str("copyVal", &c.copy_val);
        o.kv_str("icon", &c.icon);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    println!("{}", o.finish());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn math_bitwise_units_and_colors() {
        assert_eq!(evaluate("2 + 3 * 4")[0].title, "14");
        assert_eq!(evaluate("sqrt(144) + 2^8")[0].title, "268");
        assert_eq!(evaluate("0xff & 0x0f")[0].title, "15");
        assert_eq!(evaluate("-2^2")[0].title, "-4");
        assert_eq!(evaluate("(-2)^2")[0].title, "4");
        assert_eq!(evaluate("2^-3")[0].title, "0.125");
        assert_eq!(evaluate("2^3^2")[0].title, "512");

        assert_eq!(evaluate("100 km to mi")[0].title, "62.137119 mi");
        assert_eq!(evaluate("212 f to c")[0].title, "100 °C");
        assert_eq!(evaluate("2048 mib to gib")[0].title, "2 GiB");

        let color_cards = evaluate("#cba6f7");
        assert_eq!(color_cards.len(), 3);
        assert_eq!(color_cards[1].title, "rgb(203, 166, 247)");
    }

    #[test]
    fn extended_math_units_percentages_and_wcag() {
        assert_eq!(evaluate("5!")[0].title, "120");
        assert_eq!(evaluate("1_000_000 + 2.5e3")[0].title, "1002500");
        assert_eq!(evaluate("xor(0xff, 0x0f)")[0].title, "240");
        assert_eq!(evaluate("avg(10, 20, 30)")[0].title, "20");
        assert_eq!(evaluate("log2(1024)")[0].title, "10");

        let int_cards = evaluate("255");
        assert_eq!(int_cards[1].title, "0xFF");
        assert_eq!(int_cards[2].title, "0b11111111");
        assert_eq!(int_cards[3].title, "0o377");

        let neg_cards = evaluate("-5");
        assert_eq!(neg_cards[2].sub, "Binary (32-bit)");

        assert_eq!(evaluate("15% of 240")[0].title, "36");
        assert_eq!(evaluate("200 + 15%")[0].title, "230");
        assert_eq!(evaluate("100 + 50 - 10%")[0].title, "135");
        assert_eq!(evaluate("255 to oct")[0].title, "0o377");

        assert_eq!(evaluate("100 km/h to m/s")[0].title, "27.777778 m/s");
        assert_eq!(evaluate("2 l to ml")[0].title, "2000 ml");
        assert_eq!(evaluate("10 m2 to cm2")[0].title, "100000 cm²");
        assert_eq!(evaluate("2 rem to px")[0].title, "32 px");

        let hsl_cards = evaluate("hsl(0, 100%, 50%)");
        assert_eq!(hsl_cards[0].title, "#ff0000");
        assert!(evaluate("hsl(nan, 50%, 50%)").is_empty());

        let contrast_cards = evaluate("contrast #ffffff #000000");
        assert_eq!(contrast_cards[0].title, "21.00:1 · AAA");

        let spaced_contrast = evaluate("Contrast rgb(255, 255, 255) hsl(0, 0%, 0%)");
        assert_eq!(spaced_contrast[0].title, "21.00:1 · AAA");
    }
}
