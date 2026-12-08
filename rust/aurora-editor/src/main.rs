#![forbid(unsafe_code)]

mod analyze;
mod cite;
mod doc;
mod json;
mod markdown;
mod pdf;
mod templates;
mod util;

use std::env;
use std::fs;
use std::io::{self, BufRead, BufWriter, Stdout, Write};
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};

use crate::analyze::{analyze_document, find_matches_json, stats_to_json};
use crate::cite::cmd_cite_json;
use crate::doc::{
    autosave_list_json, autosave_write, export_document, list_dir_json, open_file_json,
    recent_list_json, save_file_json, spellcheck_json,
};
use crate::json::JsonOut;
use crate::markdown::render_preview_html;
use crate::templates::{template_detail_json, templates_list_json};
use crate::util::{expand_path, which};

fn write_line(writer: &Arc<Mutex<BufWriter<Stdout>>>, line: &str) -> bool {
    let Ok(mut w) = writer.lock() else {
        return false;
    };
    w.write_all(line.as_bytes()).is_ok() && w.write_all(b"\n").is_ok() && w.flush().is_ok()
}

fn send_reply(
    writer: &Arc<Mutex<BufWriter<Stdout>>>,
    id: u64,
    res: Result<String, String>,
) -> bool {
    let mut o = JsonOut::with_capacity(512);
    o.obj_start();
    o.kv_u64("id", id);
    match res {
        Ok(data_json) => {
            o.kv_bool("ok", true);
            o.kv_raw("data", &data_json);
        }
        Err(err) => {
            o.kv_bool("ok", false);
            o.kv_str("error", &err);
        }
    }
    o.obj_end();
    write_line(writer, &o.finish())
}

fn serve_loop() {
    let stdin = io::stdin();
    let writer = Arc::new(Mutex::new(BufWriter::new(io::stdout())));

    let mut ready = JsonOut::new();
    ready.obj_start();
    ready.kv_str("event", "ready");
    ready.kv_str("version", env!("CARGO_PKG_VERSION"));
    ready.obj_end();
    if !write_line(&writer, &ready.finish()) {
        return;
    }

    for line_res in stdin.lock().lines() {
        let Ok(line) = line_res else { break };
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let req = match json::parse(trimmed) {
            Ok(v) => v,
            Err(e) => {
                if !send_reply(&writer, 0, Err(format!("Invalid JSON request: {e}"))) {
                    break;
                }
                continue;
            }
        };
        let id = req.get_u64("id").unwrap_or(0);
        let Some(op) = req.get_str("op") else {
            if !send_reply(&writer, id, Err("Missing 'op'".to_string())) {
                break;
            }
            continue;
        };

        let res = match op {
            "ping" => Ok("{\"pong\":true}".to_string()),
            "open" => open_file_json(req.get_str("path").unwrap_or("")),
            "save" => save_file_json(
                req.get_str("path").unwrap_or(""),
                req.get_str("content").unwrap_or(""),
            ),
            "list_dir" => list_dir_json(req.get_str("path").unwrap_or("~")),
            "recent" => Ok(recent_list_json()),
            "templates" => Ok(templates_list_json()),
            "template_get" => template_detail_json(req.get_str("id").unwrap_or("")),
            "analyze" => {
                let st = analyze_document(req.get_str("content").unwrap_or(""));
                Ok(stats_to_json(&st))
            }
            "preview" => {
                let content = req.get_str("content").unwrap_or("");
                let accent = req.get_str("accent").unwrap_or("#cba6f7");
                let fg = req.get_str("fg").unwrap_or("#cdd6f4");
                let muted = req.get_str("muted").unwrap_or("#a6adc8");
                let surface = req.get_str("surface").unwrap_or("#313244");
                let html = render_preview_html(content, accent, fg, muted, surface);
                let mut o = JsonOut::with_capacity(html.len() + 64);
                o.obj_start();
                o.kv_str("html", &html);
                o.obj_end();
                Ok(o.finish())
            }
            "find" => Ok(find_matches_json(
                req.get_str("content").unwrap_or(""),
                req.get_str("query").unwrap_or(""),
                req.get_bool("caseSensitive").unwrap_or(false),
            )),
            "cite" => Ok(cmd_cite_json(&req)),
            "export" => export_document(
                req.get_str("format").unwrap_or("pdf"),
                req.get_str("content").unwrap_or(""),
                req.get_str("title").unwrap_or("Document"),
                req.get_str("path")
                    .or_else(|| req.get_str("out"))
                    .unwrap_or(""),
                req.get_str("preset").unwrap_or("notes"),
            ),
            "autosave" => autosave_write(
                req.get_str("draftId").unwrap_or("draft"),
                req.get_str("title").unwrap_or("Untitled"),
                req.get_str("path").unwrap_or(""),
                req.get_str("content").unwrap_or(""),
            ),
            "autosave_list" => Ok(autosave_list_json()),
            "spellcheck" => Ok(spellcheck_json(req.get_str("content").unwrap_or(""))),
            other => Err(format!("Unsupported op '{other}'")),
        };
        if !send_reply(&writer, id, res) {
            break;
        }
    }
}

fn launch_ui_ipc(file_opt: Option<&str>) -> bool {
    let Some(qs) = which("qs") else {
        return false;
    };
    let status = if let Some(f) = file_opt {
        let abs = expand_path(f);
        Command::new(qs)
            .args([
                "ipc",
                "call",
                "aurora",
                "openEditor",
                &abs.to_string_lossy(),
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
    } else {
        Command::new(qs)
            .args(["ipc", "call", "aurora", "toggleEditor"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
    };
    status.is_ok_and(|s| s.success())
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("serve") => serve_loop(),
        Some("version") => {
            println!(
                "{{\"name\":\"aurora-editor\",\"version\":\"{}\"}}",
                env!("CARGO_PKG_VERSION")
            );
        }
        Some("templates") => {
            println!("{}", templates_list_json());
        }
        Some("stats") => {
            let Some(p) = args.get(1) else {
                eprintln!("Usage: aurora-editor stats <file>");
                std::process::exit(1);
            };
            let abs = expand_path(p);
            let txt = match fs::read_to_string(&abs) {
                Ok(t) => t,
                Err(e) => {
                    eprintln!("Error reading {}: {e}", abs.display());
                    std::process::exit(1);
                }
            };
            println!("{}", stats_to_json(&analyze_document(&txt)));
        }
        Some("export") => {
            if args.len() < 4 {
                eprintln!("Usage: aurora-editor export <pdf|rtf|html|txt> <input> <output> [academic|resume|notes]");
                std::process::exit(1);
            }
            let fmt = &args[1];
            let inp = expand_path(&args[2]);
            let outp = &args[3];
            let preset = args.get(4).map(String::as_str).unwrap_or("notes");
            let txt = match fs::read_to_string(&inp) {
                Ok(t) => t,
                Err(e) => {
                    eprintln!("Error reading {}: {e}", inp.display());
                    std::process::exit(1);
                }
            };
            let title = inp
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("Document");
            match export_document(fmt, &txt, title, outp, preset) {
                Ok(res) => println!("{res}"),
                Err(e) => {
                    eprintln!("Export failed: {e}");
                    std::process::exit(1);
                }
            }
        }
        Some("-h" | "--help" | "help") => {
            println!(
                "Aurora Writer (aurora-editor) {}\nUsage:\n  aurora-editor [file]                               Open in Aurora Writer UI\n  aurora-editor serve                                Run NDJSON IPC backend\n  aurora-editor templates                            List School & Jobs templates\n  aurora-editor stats <file>                         Analyze word count & readability\n  aurora-editor export <pdf|rtf|html|txt> <in> <out> [academic|resume|notes]",
                env!("CARGO_PKG_VERSION")
            );
        }
        Some(file_arg) => {
            if !launch_ui_ipc(Some(file_arg)) {
                eprintln!("Quickshell Aurora Writer IPC not active. Run inside Aurora Shell or use CLI subcommands (--help).");
                std::process::exit(1);
            }
        }
        None => {
            if !launch_ui_ipc(None) {
                println!(
                    "Aurora Writer (aurora-editor) {}\nRun inside Aurora Shell, or pass --help for CLI options.",
                    env!("CARGO_PKG_VERSION")
                );
            }
        }
    }
}
