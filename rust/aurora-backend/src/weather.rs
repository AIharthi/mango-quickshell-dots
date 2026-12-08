use std::fs;

use crate::json::{self, JsonOut, JsonVal};
use crate::util::{atomic_write, cache_dir, config_dir, now_unix_secs, run_stdout};

const CACHE_TTL_SECS: i64 = 1800;

pub fn map_icon(code_str: &str) -> &'static str {
    let Ok(c) = code_str.trim().parse::<i32>() else {
        return "󰖐";
    };
    if c == 113 {
        "󰖙"
    } else if c == 116 {
        "󰖕"
    } else if matches!(c, 119 | 122) {
        "󰖐"
    } else if matches!(c, 143 | 248 | 260) {
        "󰖑"
    } else if matches!(c, 200 | 386 | 389 | 392 | 395) {
        "󰙾"
    } else if matches!(
        c,
        179 | 182 | 185 | 227 | 230 | 323 | 326 | 329 | 332 | 335 | 338 | 368 | 371 | 374 | 377
    ) {
        "󰖘"
    } else if c >= 176 {
        "󰖗"
    } else {
        "󰖐"
    }
}

pub fn build_wttr_url(location: &str) -> String {
    let trimmed = location.trim();
    if trimmed.is_empty() {
        return "https://wttr.in/?format=j1".to_string();
    }
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut encoded = String::with_capacity(trimmed.len());
    for b in trimmed.replace(' ', "+").into_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~' | b',' | b'+') {
            encoded.push(b as char);
        } else {
            encoded.push('%');
            encoded.push(HEX[(b >> 4) as usize] as char);
            encoded.push(HEX[(b & 0x0F) as usize] as char);
        }
    }
    format!("https://wttr.in/{encoded}?format=j1")
}

fn first_arr_obj<'a>(val: &'a JsonVal, key: &str) -> Option<&'a JsonVal> {
    val.get(key)
        .and_then(JsonVal::as_arr)
        .and_then(|a| a.first())
}

fn cache_matches(cached: &JsonVal, location: &str, units: &str) -> bool {
    cached.get_bool("available").unwrap_or(false)
        && cached.get_str("_location").unwrap_or("") == location
        && cached.get_str("_units").unwrap_or("C") == units
}

pub fn format_wttr_payload(
    raw_wttr: &str,
    location: &str,
    units: &str,
    now_secs: i64,
    updated_hhmm: &str,
) -> Result<String, String> {
    let data = json::parse(raw_wttr).map_err(|_| "Invalid wttr.in JSON".to_string())?;
    let cur = first_arr_obj(&data, "current_condition")
        .ok_or_else(|| "Missing current_condition".to_string())?;

    let temp_key = if units == "F" { "temp_F" } else { "temp_C" };
    let feels_key = if units == "F" {
        "FeelsLikeF"
    } else {
        "FeelsLikeC"
    };
    let temp_val = cur.get_str(temp_key).unwrap_or("");
    let feels_val = cur.get_str(feels_key).unwrap_or(temp_val);
    let cond_val = first_arr_obj(cur, "weatherDesc")
        .and_then(|o| o.get_str("value"))
        .unwrap_or("Clear");
    let hum_val = cur.get_str("humidity").unwrap_or("0");
    let wind_val = if units == "F" {
        format!("{} mph", cur.get_str("windspeedMiles").unwrap_or("0"))
    } else {
        format!("{} km/h", cur.get_str("windspeedKmph").unwrap_or("0"))
    };
    let code = cur.get_str("weatherCode").unwrap_or("113");

    let area_val = first_arr_obj(&data, "nearest_area")
        .and_then(|a| first_arr_obj(a, "areaName"))
        .and_then(|o| o.get_str("value"))
        .unwrap_or("");
    let area_name = if !area_val.is_empty() {
        area_val
    } else if !location.is_empty() {
        location
    } else {
        "Local"
    };

    let mut o = JsonOut::with_capacity(512);
    o.obj_start();
    o.kv_bool("available", true);
    o.kv_str("temp", &format!("{temp_val}°{units}"));
    o.kv_str("feelsLike", &format!("{feels_val}°{units}"));
    o.kv_str("condition", cond_val);
    o.kv_str("humidity", &format!("{hum_val}%"));
    o.kv_str("wind", &wind_val);
    o.kv_str("location", area_name);
    o.kv_str("icon", map_icon(code));
    o.kv_str("updated", updated_hhmm);
    o.key("forecast");
    o.arr_start();
    if let Some(days) = data.get("weather").and_then(JsonVal::as_arr) {
        let min_key = if units == "F" { "mintempF" } else { "mintempC" };
        let max_key = if units == "F" { "maxtempF" } else { "maxtempC" };
        for day in days.iter().take(3) {
            if !matches!(day, JsonVal::Obj(_)) {
                continue;
            }
            let hourly = day.get("hourly").and_then(JsonVal::as_arr).unwrap_or(&[]);
            let mid = hourly.get(hourly.len() / 2);
            let f_code = mid.and_then(|m| m.get_str("weatherCode")).unwrap_or(code);
            let f_desc = mid
                .and_then(|m| first_arr_obj(m, "weatherDesc"))
                .and_then(|obj| obj.get_str("value"))
                .unwrap_or(cond_val);
            o.obj_start();
            o.kv_str("date", day.get_str("date").unwrap_or(""));
            o.kv_str("min", day.get_str(min_key).unwrap_or(""));
            o.kv_str("max", day.get_str(max_key).unwrap_or(""));
            o.kv_str("icon", map_icon(f_code));
            o.kv_str("desc", f_desc);
            o.obj_end();
        }
    }
    o.arr_end();
    o.kv_i64("_ts", now_secs);
    o.kv_str("_location", location);
    o.kv_str("_units", units);
    o.obj_end();
    Ok(o.finish())
}

pub fn cmd_weather(args: &[String]) -> Result<(), String> {
    let force = args.iter().any(|a| a == "--force");

    let prefs_path = config_dir().join("quickshell").join("shell-prefs.json");
    let prefs = fs::read_to_string(&prefs_path)
        .ok()
        .and_then(|raw| json::parse(&raw).ok())
        .unwrap_or(JsonVal::Null);

    if !prefs.get_bool("weatherEnabled").unwrap_or(false) {
        println!("{{\"available\":false}}");
        return Ok(());
    }

    let location = prefs
        .get_str("weatherLocation")
        .unwrap_or("")
        .trim()
        .to_string();
    let units = if prefs
        .get_str("weatherUnits")
        .unwrap_or("C")
        .trim()
        .eq_ignore_ascii_case("F")
    {
        "F"
    } else {
        "C"
    };

    let cache_path = cache_dir().join("quickshell").join("weather.json");
    let raw_cached = fs::read_to_string(&cache_path).ok();
    let cached_val = raw_cached.as_deref().and_then(|raw| json::parse(raw).ok());

    let now_secs = now_unix_secs();
    if !force {
        if let (Some(raw), Some(cv)) = (raw_cached.as_deref(), cached_val.as_ref()) {
            let ts = cv.get_f64("_ts").unwrap_or(0.0);
            if cache_matches(cv, &location, units)
                && ((now_secs as f64) - ts) < (CACHE_TTL_SECS as f64)
            {
                println!("{}", raw.trim());
                return Ok(());
            }
        }
    }

    let url = build_wttr_url(&location);
    if let Some(body) = run_curl_wttr(&url) {
        let hhmm = run_stdout("date", &["+%H:%M"]).unwrap_or_else(|| "00:00".to_string());
        if let Ok(payload) = format_wttr_payload(&body, &location, units, now_secs, &hhmm) {
            let mut file_bytes = payload.as_bytes().to_vec();
            file_bytes.push(b'\n');
            let _ = atomic_write(&cache_path, &file_bytes, 0o600);
            println!("{payload}");
            return Ok(());
        }
    }

    if let (Some(raw), Some(cv)) = (raw_cached.as_deref(), cached_val.as_ref()) {
        if cache_matches(cv, &location, units) {
            println!("{}", raw.trim());
            return Ok(());
        }
    }

    println!("{{\"available\":false}}");
    Ok(())
}

fn run_curl_wttr(url: &str) -> Option<String> {
    let out = std::process::Command::new("curl")
        .args(["-fsSL", "--max-time", "4", "-A", "Aurora-Shell/2.1", url])
        .output()
        .ok()?;
    if out.status.success() {
        Some(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_icons_and_builds_wttr_url() {
        assert_eq!(map_icon("113"), "󰖙");
        assert_eq!(map_icon("116"), "󰖕");
        assert_eq!(map_icon("119"), "󰖐");
        assert_eq!(map_icon("248"), "󰖑");
        assert_eq!(map_icon("389"), "󰙾");
        assert_eq!(map_icon("338"), "󰖘");
        assert_eq!(map_icon("296"), "󰖗");
        assert_eq!(map_icon("invalid"), "󰖐");

        assert_eq!(build_wttr_url(""), "https://wttr.in/?format=j1");
        assert_eq!(
            build_wttr_url("New York, NY"),
            "https://wttr.in/New+York,+NY?format=j1"
        );
    }

    #[test]
    fn parses_sample_wttr_json_in_celsius_and_fahrenheit() {
        let sample = r#"{
            "current_condition": [{
                "temp_C": "22",
                "temp_F": "72",
                "FeelsLikeC": "21",
                "FeelsLikeF": "70",
                "humidity": "55",
                "windspeedKmph": "14",
                "windspeedMiles": "9",
                "weatherCode": "116",
                "weatherDesc": [{"value": "Partly cloudy"}]
            }],
            "nearest_area": [{
                "areaName": [{"value": "Seattle"}]
            }],
            "weather": [
                {
                    "date": "2026-12-08",
                    "mintempC": "10",
                    "maxtempC": "23",
                    "mintempF": "50",
                    "maxtempF": "73",
                    "hourly": [
                        {"weatherCode": "113", "weatherDesc": [{"value": "Sunny"}]},
                        {"weatherCode": "116", "weatherDesc": [{"value": "Partly cloudy"}]}
                    ]
                }
            ]
        }"#;

        let c_json = format_wttr_payload(sample, "", "C", 1700000000, "12:34").expect("C payload");
        let cv = json::parse(&c_json).expect("parse C");
        assert_eq!(cv.get_bool("available"), Some(true));
        assert_eq!(cv.get_str("temp"), Some("22°C"));
        assert_eq!(cv.get_str("feelsLike"), Some("21°C"));
        assert_eq!(cv.get_str("wind"), Some("14 km/h"));
        assert_eq!(cv.get_str("location"), Some("Seattle"));
        assert_eq!(cv.get_str("icon"), Some("󰖕"));
        let fc = cv.get("forecast").and_then(JsonVal::as_arr).unwrap();
        assert_eq!(fc.len(), 1);
        assert_eq!(fc[0].get_str("min"), Some("10"));
        assert_eq!(fc[0].get_str("max"), Some("23"));

        let f_json =
            format_wttr_payload(sample, "Seattle", "F", 1700000000, "12:34").expect("F payload");
        let fv = json::parse(&f_json).expect("parse F");
        assert_eq!(fv.get_str("temp"), Some("72°F"));
        assert_eq!(fv.get_str("wind"), Some("9 mph"));
        assert_eq!(fv.get_str("_units"), Some("F"));
    }
}
