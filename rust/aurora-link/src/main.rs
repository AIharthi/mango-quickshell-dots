#![forbid(unsafe_code)]

mod audio_bridge;
mod config;
mod crypto;
mod daemon;
mod json;
mod mdns;
mod proto;
mod quickshare;
mod util;

use std::env;

use crate::config::{gen_six_digit_pin, LinkConfig};
use crate::daemon::{offline_status_json, run_daemon, send_ipc, socket_path};
use crate::json::JsonOut;

fn print_err_exit(msg: &str) -> ! {
    let mut o = JsonOut::with_capacity(128);
    o.obj_start();
    o.kv_bool("ok", false);
    o.kv_str("error", msg);
    o.obj_end();
    println!("{}", o.finish());
    std::process::exit(1);
}

fn ipc_or_err(json_req: &str) -> Result<String, String> {
    send_ipc(&socket_path(), json_req)
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let Some(cmd) = args.first().map(String::as_str) else {
        print_err_exit(
            "Usage: aurora-link <version|daemon|status|stop|config|regen-pin|unpair|disconnect-audio|scan|peers|send|send-text|accept|reject|cancel|clear-history>",
        );
    };
    let rest = &args[1..];

    match cmd {
        "version" => {
            println!(
                "{{\"name\":\"aurora-link\",\"version\":\"{}\"}}",
                env!("CARGO_PKG_VERSION")
            );
        }
        "daemon" => {
            if let Err(e) = run_daemon() {
                print_err_exit(&e);
            }
        }
        "status" | "peers" => match ipc_or_err("{\"cmd\":\"status\"}") {
            Ok(resp) => println!("{resp}"),
            Err(_) => println!("{}", offline_status_json()),
        },
        "stop" => match ipc_or_err("{\"cmd\":\"stop\"}") {
            Ok(resp) => println!("{resp}"),
            Err(e) => print_err_exit(&e),
        },
        "config" => {
            let Some(key) = rest.first() else {
                print_err_exit("Usage: aurora-link config <key> <value>");
            };
            let Some(val) = rest.get(1) else {
                print_err_exit("Usage: aurora-link config <key> <value>");
            };
            let mut o = JsonOut::with_capacity(128);
            o.obj_start();
            o.kv_str("cmd", "config");
            o.kv_str("key", key);
            o.kv_str("val", val);
            o.obj_end();
            match ipc_or_err(&o.finish()) {
                Ok(resp) => println!("{resp}"),
                Err(_) => {
                    let mut cfg = LinkConfig::load();
                    if let Err(e) = cfg.set_field(key, val) {
                        print_err_exit(&e);
                    }
                    if let Err(e) = cfg.save() {
                        print_err_exit(&e);
                    }
                    println!("{}", offline_status_json());
                }
            }
        }
        "regen-pin" => match ipc_or_err("{\"cmd\":\"regen-pin\"}") {
            Ok(resp) => println!("{resp}"),
            Err(_) => {
                let mut cfg = LinkConfig::load();
                cfg.audio_pin = gen_six_digit_pin();
                if let Err(e) = cfg.save() {
                    print_err_exit(&e);
                }
                println!("{}", offline_status_json());
            }
        },
        "unpair" => {
            let Some(id) = rest.first() else {
                print_err_exit("Usage: aurora-link unpair <device-id>");
            };
            let mut o = JsonOut::with_capacity(96);
            o.obj_start();
            o.kv_str("cmd", "unpair");
            o.kv_str("id", id);
            o.obj_end();
            match ipc_or_err(&o.finish()) {
                Ok(resp) => println!("{resp}"),
                Err(_) => {
                    let mut cfg = LinkConfig::load();
                    cfg.trusted_audio_devices.retain(|d| d.id != *id);
                    if let Err(e) = cfg.save() {
                        print_err_exit(&e);
                    }
                    println!("{}", offline_status_json());
                }
            }
        }
        "disconnect-audio" => match ipc_or_err("{\"cmd\":\"disconnect-audio\"}") {
            Ok(resp) => println!("{resp}"),
            Err(e) => print_err_exit(&e),
        },
        "scan" => match ipc_or_err("{\"cmd\":\"scan\"}") {
            Ok(resp) => println!("{resp}"),
            Err(e) => print_err_exit(&e),
        },
        "accept" | "reject" | "cancel" => {
            let Some(id) = rest.first() else {
                print_err_exit(&format!("Usage: aurora-link {cmd} <transfer-id>"));
            };
            let mut o = JsonOut::with_capacity(96);
            o.obj_start();
            o.kv_str("cmd", cmd);
            o.kv_str("id", id);
            o.obj_end();
            match ipc_or_err(&o.finish()) {
                Ok(resp) => println!("{resp}"),
                Err(e) => print_err_exit(&e),
            }
        }
        "clear-history" => match ipc_or_err("{\"cmd\":\"clear-history\"}") {
            Ok(resp) => println!("{resp}"),
            Err(e) => print_err_exit(&e),
        },
        "send" => {
            let Some(target) = rest.first() else {
                print_err_exit("Usage: aurora-link send <peer|ip:port> <file...>");
            };
            let files = &rest[1..];
            if files.is_empty() {
                print_err_exit("Usage: aurora-link send <peer|ip:port> <file...>");
            }
            let mut o = JsonOut::with_capacity(256);
            o.obj_start();
            o.kv_str("cmd", "send");
            o.kv_str("target", target);
            o.key("files");
            o.arr_start();
            for f in files {
                o.str(f);
            }
            o.arr_end();
            o.obj_end();
            match ipc_or_err(&o.finish()) {
                Ok(resp) => println!("{resp}"),
                Err(e) => print_err_exit(&e),
            }
        }
        "send-text" => {
            let Some(target) = rest.first() else {
                print_err_exit("Usage: aurora-link send-text <peer|ip:port> <text>");
            };
            let text = rest[1..].join(" ");
            if text.is_empty() {
                print_err_exit("Text cannot be empty");
            }
            let mut o = JsonOut::with_capacity(256);
            o.obj_start();
            o.kv_str("cmd", "send-text");
            o.kv_str("target", target);
            o.kv_str("text", &text);
            o.obj_end();
            match ipc_or_err(&o.finish()) {
                Ok(resp) => println!("{resp}"),
                Err(e) => print_err_exit(&e),
            }
        }
        other => print_err_exit(&format!("Unknown subcommand '{other}'")),
    }
}
