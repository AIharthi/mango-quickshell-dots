use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::Write as _;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::json::JsonOut;
use crate::util::{expand_path, is_same_or_subpath, percent_encode_path};

static BATCH_RENAME_SEQ: AtomicU64 = AtomicU64::new(0);

pub fn unique_dest_path(target: &Path) -> PathBuf {
    if fs::symlink_metadata(target).is_err() {
        return target.to_path_buf();
    }
    let parent = target.parent().unwrap_or_else(|| Path::new("/"));
    let name = target
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("item");
    let (stem, ext) = match name.rfind('.') {
        Some(idx) if idx > 0 => (&name[..idx], Some(&name[idx..])),
        _ => (name, None),
    };
    for n in 1u32..10_000 {
        let cand_name = if n == 1 {
            if let Some(e) = ext {
                format!("{stem} (copy){e}")
            } else {
                format!("{stem} (copy)")
            }
        } else if let Some(e) = ext {
            format!("{stem} (copy {n}){e}")
        } else {
            format!("{stem} (copy {n})")
        };
        let cand = parent.join(cand_name);
        if fs::symlink_metadata(&cand).is_err() {
            return cand;
        }
    }
    target.to_path_buf()
}

pub fn remove_any(path: &Path) -> Result<(), String> {
    let lmeta =
        fs::symlink_metadata(path).map_err(|e| format!("Cannot stat '{}': {e}", path.display()))?;
    if lmeta.file_type().is_symlink() || !lmeta.is_dir() {
        fs::remove_file(path).map_err(|e| format!("Remove '{}': {e}", path.display()))
    } else {
        fs::remove_dir_all(path).map_err(|e| format!("Remove dir '{}': {e}", path.display()))
    }
}

pub fn copy_recursive_raw(src: &Path, dst: &Path) -> Result<u64, String> {
    let lmeta = fs::symlink_metadata(src).map_err(|e| format!("Stat '{}': {e}", src.display()))?;
    if lmeta.file_type().is_symlink() {
        let link_target =
            fs::read_link(src).map_err(|e| format!("Read symlink '{}': {e}", src.display()))?;
        std::os::unix::fs::symlink(&link_target, dst)
            .map_err(|e| format!("Create symlink '{}': {e}", dst.display()))?;
        return Ok(0);
    }
    if lmeta.is_dir() {
        fs::create_dir_all(dst).map_err(|e| format!("Create dir '{}': {e}", dst.display()))?;
        let _ = fs::set_permissions(dst, lmeta.permissions());
        let mut bytes = 0u64;
        let rd = fs::read_dir(src).map_err(|e| format!("Read dir '{}': {e}", src.display()))?;
        for entry in rd {
            let entry = entry.map_err(|e| format!("Dir entry: {e}"))?;
            let child_src = entry.path();
            let child_dst = dst.join(entry.file_name());
            bytes = bytes.saturating_add(copy_recursive_raw(&child_src, &child_dst)?);
        }
        Ok(bytes)
    } else {
        if let Some(p) = dst.parent() {
            fs::create_dir_all(p).map_err(|e| format!("Create parent dir: {e}"))?;
        }
        let copied = fs::copy(src, dst)
            .map_err(|e| format!("Copy '{}' -> '{}': {e}", src.display(), dst.display()))?;
        let _ = fs::set_permissions(dst, lmeta.permissions());
        Ok(copied)
    }
}

pub fn move_single(src: &Path, dst: &Path) -> Result<(), String> {
    match fs::rename(src, dst) {
        Ok(()) => Ok(()),
        Err(e) if e.raw_os_error() == Some(18) => {
            // EXDEV cross-device fallback
            copy_recursive_raw(src, dst)?;
            remove_any(src)?;
            Ok(())
        }
        Err(e) => Err(format!(
            "Move '{}' -> '{}': {e}",
            src.display(),
            dst.display()
        )),
    }
}

pub fn mkdir(raw_path: &str, name: Option<&str>) -> Result<String, String> {
    let base = expand_path(raw_path);
    let target = match name.map(str::trim).filter(|s| !s.is_empty()) {
        Some(n) => {
            if n.contains('/') || n == "." || n == ".." {
                return Err("Invalid folder name".to_string());
            }
            base.join(n)
        }
        None => base,
    };
    if fs::symlink_metadata(&target).is_ok() {
        return Err(format!("Already exists: {}", target.display()));
    }
    fs::create_dir_all(&target)
        .map_err(|e| format!("Create folder '{}': {e}", target.display()))?;
    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_str("path", &target.to_string_lossy());
    out.obj_end();
    Ok(out.finish())
}

pub fn touch(raw_path: &str, name: Option<&str>) -> Result<String, String> {
    let base = expand_path(raw_path);
    let target = match name.map(str::trim).filter(|s| !s.is_empty()) {
        Some(n) => {
            if n.contains('/') || n == "." || n == ".." {
                return Err("Invalid file name".to_string());
            }
            base.join(n)
        }
        None => base,
    };
    if fs::symlink_metadata(&target).is_ok() {
        return Err(format!("Already exists: {}", target.display()));
    }
    if let Some(p) = target.parent() {
        fs::create_dir_all(p).map_err(|e| format!("Create parent dir: {e}"))?;
    }
    File::create(&target).map_err(|e| format!("Create file '{}': {e}", target.display()))?;
    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_str("path", &target.to_string_lossy());
    out.obj_end();
    Ok(out.finish())
}

pub fn rename_item(raw_path: &str, new_name: &str) -> Result<String, String> {
    let clean = new_name.trim();
    if clean.is_empty() || clean.contains('/') || clean == "." || clean == ".." {
        return Err("Invalid target name".to_string());
    }
    let src = expand_path(raw_path);
    if fs::symlink_metadata(&src).is_err() {
        return Err(format!("Source does not exist: {}", src.display()));
    }
    let parent = src.parent().ok_or("Cannot rename root directory")?;
    let dst = parent.join(clean);
    if dst == src {
        return Ok("{\"renamed\":false}".to_string());
    }
    if fs::symlink_metadata(&dst).is_ok() {
        return Err(format!("Target already exists: {}", dst.display()));
    }
    fs::rename(&src, &dst)
        .map_err(|e| format!("Rename '{}' -> '{}': {e}", src.display(), dst.display()))?;
    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_bool("renamed", true);
    out.kv_str("path", &dst.to_string_lossy());
    out.obj_end();
    Ok(out.finish())
}

pub fn batch_rename(items: &[(String, String)]) -> Result<String, String> {
    if items.is_empty() {
        return Err("No items provided for batch rename".to_string());
    }
    if items.len() > 1000 {
        return Err("Batch rename limited to 1000 items".to_string());
    }
    let mut plan: Vec<(PathBuf, PathBuf)> = Vec::with_capacity(items.len());
    let mut seen_src: HashSet<PathBuf> = HashSet::with_capacity(items.len());
    let mut seen_dst: HashSet<PathBuf> = HashSet::with_capacity(items.len());

    for (raw_src, raw_name) in items {
        let clean = raw_name.trim();
        if clean.is_empty()
            || clean.contains('/')
            || clean.contains('\0')
            || clean == "."
            || clean == ".."
        {
            return Err(format!("Invalid target filename '{raw_name}'"));
        }
        let src = expand_path(raw_src);
        if fs::symlink_metadata(&src).is_err() {
            return Err(format!("Source does not exist: {}", src.display()));
        }
        if !seen_src.insert(src.clone()) {
            return Err(format!("Duplicate source path: {}", src.display()));
        }
        let parent = src.parent().ok_or("Cannot rename root directory")?;
        let dst = parent.join(clean);
        if !seen_dst.insert(dst.clone()) {
            return Err(format!("Target filename collision: {}", dst.display()));
        }
        if dst != src {
            plan.push((src, dst));
        }
    }

    if plan.is_empty() {
        return Ok("{\"count\":0,\"renamed\":[]}".to_string());
    }

    let moving_srcs: HashSet<PathBuf> = plan.iter().map(|(s, _)| s.clone()).collect();
    for (_, dst) in &plan {
        if !moving_srcs.contains(dst) && fs::symlink_metadata(dst).is_ok() {
            return Err(format!("Target already exists: {}", dst.display()));
        }
    }

    // Two-phase atomic-per-directory rename supports swap/cycle renames cleanly.
    let seq = BATCH_RENAME_SEQ.fetch_add(1, Ordering::Relaxed);
    let pid = std::process::id();
    let mut temps: Vec<(PathBuf, PathBuf, PathBuf)> = Vec::with_capacity(plan.len());
    for (idx, (src, dst)) in plan.into_iter().enumerate() {
        let parent = src.parent().ok_or("Missing parent dir")?;
        let tmp = parent.join(format!(".aurora_br_tmp_{pid}_{seq}_{idx}"));
        if let Err(e) = fs::rename(&src, &tmp) {
            for (orig_src, orig_tmp, _) in temps.into_iter().rev() {
                let _ = fs::rename(&orig_tmp, &orig_src);
            }
            return Err(format!(
                "Batch rename staging failed '{}': {e}",
                src.display()
            ));
        }
        temps.push((src, tmp, dst));
    }

    let mut moved: Vec<(String, String)> = Vec::with_capacity(temps.len());
    for i in 0..temps.len() {
        let (ref src, ref tmp, ref dst) = temps[i];
        if let Err(e) = fs::rename(tmp, dst) {
            // Roll back remaining temp files best-effort
            for (orig_src, orig_tmp, _) in temps.iter().skip(i) {
                let _ = fs::rename(orig_tmp, orig_src);
            }
            return Err(format!(
                "Batch rename final move failed '{}': {e}",
                dst.display()
            ));
        }
        moved.push((
            src.to_string_lossy().into_owned(),
            dst.to_string_lossy().into_owned(),
        ));
    }

    let mut out = JsonOut::with_capacity(moved.len() * 64 + 32);
    out.obj_start();
    out.kv_u64("count", moved.len() as u64);
    out.key("renamed");
    out.arr_start();
    for (from, to) in moved {
        out.obj_start();
        out.kv_str("from", &from);
        out.kv_str("to", &to);
        out.obj_end();
    }
    out.arr_end();
    out.obj_end();
    Ok(out.finish())
}

pub fn delete_paths(raw_paths: &[String]) -> Result<String, String> {
    let mut count = 0u64;
    for raw in raw_paths {
        let p = expand_path(raw);
        remove_any(&p)?;
        count += 1;
    }
    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_u64("deleted", count);
    out.obj_end();
    Ok(out.finish())
}

fn apply_chmod_single(path: &Path, mode_spec: &str) -> Result<u32, String> {
    let meta = fs::symlink_metadata(path).map_err(|e| format!("Stat '{}': {e}", path.display()))?;
    if meta.file_type().is_symlink() {
        return Ok(meta.permissions().mode() & 0o7777);
    }
    let mut perms = meta.permissions();
    let new_mode = match mode_spec {
        "+x" => perms.mode() | 0o111,
        "-x" => perms.mode() & !0o111,
        other => {
            let clean = other.trim().trim_start_matches("0o");
            u32::from_str_radix(clean, 8)
                .map_err(|_| format!("Invalid octal mode '{mode_spec}'"))?
        }
    } & 0o7777;
    perms.set_mode(new_mode);
    fs::set_permissions(path, perms).map_err(|e| format!("Chmod '{}': {e}", path.display()))?;
    Ok(new_mode)
}

fn apply_chmod_recursive(path: &Path, mode_spec: &str, count: &mut u64) -> Result<(), String> {
    let meta = fs::symlink_metadata(path).map_err(|e| format!("Stat '{}': {e}", path.display()))?;
    if meta.file_type().is_symlink() {
        return Ok(());
    }
    apply_chmod_single(path, mode_spec)?;
    *count += 1;
    if meta.is_dir() {
        let rd = fs::read_dir(path).map_err(|e| format!("Read dir '{}': {e}", path.display()))?;
        for ent in rd {
            let ent = ent.map_err(|e| format!("Dir entry '{}': {e}", path.display()))?;
            apply_chmod_recursive(&ent.path(), mode_spec, count)?;
        }
    }
    Ok(())
}

pub fn chmod_path(raw_path: &str, mode_str: &str, recursive: bool) -> Result<String, String> {
    let target = expand_path(raw_path);
    let spec = mode_str.trim();
    if spec.is_empty() {
        return Err("Missing chmod mode".to_string());
    }
    if spec != "+x" && spec != "-x" {
        let clean = spec.trim_start_matches("0o");
        u32::from_str_radix(clean, 8).map_err(|_| format!("Invalid octal mode '{mode_str}'"))?;
    }
    let root_mode = apply_chmod_single(&target, spec)?;
    let mut count = 1u64;
    if recursive {
        if let Ok(meta) = fs::symlink_metadata(&target) {
            if !meta.file_type().is_symlink() && meta.is_dir() {
                let rd = fs::read_dir(&target)
                    .map_err(|e| format!("Read dir '{}': {e}", target.display()))?;
                for ent in rd {
                    let ent = ent.map_err(|e| format!("Dir entry '{}': {e}", target.display()))?;
                    apply_chmod_recursive(&ent.path(), spec, &mut count)?;
                }
            }
        }
    }
    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_str("path", &target.to_string_lossy());
    out.kv_str("modeOctal", &format!("{root_mode:04o}"));
    out.kv_u64("count", count);
    out.obj_end();
    Ok(out.finish())
}

pub fn copy_or_move<F>(
    raw_sources: &[String],
    raw_dest_dir: &str,
    is_move: bool,
    overwrite: bool,
    mut on_progress: F,
) -> Result<String, String>
where
    F: FnMut(usize, usize, &str),
{
    let dest_dir = expand_path(raw_dest_dir);
    if !dest_dir.is_dir() {
        return Err(format!(
            "Destination is not a directory: {}",
            dest_dir.display()
        ));
    }
    let total = raw_sources.len();
    let mut last_emit = Instant::now() - Duration::from_secs(1);
    let mut done = 0usize;
    let mut created_paths = Vec::with_capacity(total);

    for (idx, raw) in raw_sources.iter().enumerate() {
        let src = expand_path(raw);
        if fs::symlink_metadata(&src).is_err() {
            return Err(format!("Source not found: {}", src.display()));
        }
        if is_same_or_subpath(&dest_dir, &src) {
            return Err(format!(
                "Cannot {} '{}' inside itself",
                if is_move { "move" } else { "copy" },
                src.display()
            ));
        }
        let fname = src
            .file_name()
            .and_then(|n| n.to_str())
            .ok_or("Invalid source filename")?;
        if last_emit.elapsed() >= Duration::from_millis(75) || idx == 0 {
            on_progress(idx, total, fname);
            last_emit = Instant::now();
        }
        let mut target = dest_dir.join(fname);
        if is_move && target == src {
            done += 1;
            continue;
        }
        if fs::symlink_metadata(&target).is_ok() {
            if overwrite && target != src {
                remove_any(&target)?;
            } else {
                target = unique_dest_path(&target);
            }
        }
        if is_move {
            move_single(&src, &target)?;
        } else {
            copy_recursive_raw(&src, &target)?;
        }
        created_paths.push(target.to_string_lossy().into_owned());
        done += 1;
    }

    on_progress(total, total, "");

    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_u64("count", done as u64);
    out.kv_str("destDir", &dest_dir.to_string_lossy());
    out.key("created");
    out.arr_start();
    for p in &created_paths {
        out.str(p);
    }
    out.arr_end();
    out.obj_end();
    Ok(out.finish())
}

pub fn validate_archive_member(member: &str) -> Result<(), String> {
    if member.is_empty() {
        return Ok(());
    }
    if member.contains('\0') {
        return Err("Archive contains NUL byte in entry name".to_string());
    }
    if member.starts_with('/') || member.starts_with('\\') {
        return Err(format!("Unsafe absolute path in archive: {member}"));
    }
    let bytes = member.as_bytes();
    if bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        return Err(format!("Unsafe drive path in archive: {member}"));
    }
    for comp in member.split(['/', '\\']) {
        if comp == ".." {
            return Err(format!("Unsafe parent traversal in archive: {member}"));
        }
    }
    Ok(())
}

pub fn check_relative_within_root(member_path: &str, target: &str) -> Result<(), String> {
    if target.contains('\0') {
        return Err("Archive contains NUL byte in link target".to_string());
    }
    if target.starts_with('/') || target.starts_with('\\') {
        return Err(format!("Unsafe absolute link target in archive: {target}"));
    }
    let bytes = target.as_bytes();
    if bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' {
        return Err(format!("Unsafe drive link target in archive: {target}"));
    }
    let parent = Path::new(member_path)
        .parent()
        .unwrap_or_else(|| Path::new(""));
    let mut depth: isize = 0;
    for comp in parent.components() {
        match comp {
            std::path::Component::Normal(_) => depth += 1,
            std::path::Component::CurDir => {}
            _ => return Err(format!("Unsafe archive member path: {member_path}")),
        }
    }
    for comp in target.split(['/', '\\']) {
        if comp.is_empty() || comp == "." {
            continue;
        }
        if comp == ".." {
            depth -= 1;
            if depth < 0 {
                return Err(format!(
                    "Unsafe link target escapes archive root: {member_path} -> {target}"
                ));
            }
        } else {
            depth += 1;
        }
    }
    Ok(())
}

fn validate_archive_before_extract(archive: &Path, is_zip: bool) -> Result<(), String> {
    if is_zip {
        let list_out = Command::new("unzip")
            .args(["-Z1", "--"])
            .arg(archive)
            .stdin(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("Failed to inspect zip archive: {e}"))?;
        if !list_out.status.success() {
            let msg = String::from_utf8_lossy(&list_out.stderr).trim().to_string();
            return Err(if msg.is_empty() {
                "Failed to list zip archive entries".to_string()
            } else {
                msg
            });
        }
        let text = String::from_utf8_lossy(&list_out.stdout);
        for line in text.lines() {
            let m = line.trim_end_matches('\r');
            validate_archive_member(m)?;
        }
        // Reject symlinks inside untrusted zip archives if zipinfo shows symlink mode.
        if let Ok(detail_out) = Command::new("unzip")
            .args(["-Z", "--"])
            .arg(archive)
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
        {
            if detail_out.status.success() {
                let dtxt = String::from_utf8_lossy(&detail_out.stdout);
                for line in dtxt.lines() {
                    let trimmed = line.trim_start();
                    if let Some(first_tok) = trimmed.split_whitespace().next() {
                        if first_tok.len() == 10 && first_tok.starts_with('l') {
                            return Err("Refusing to extract symlink from zip archive".to_string());
                        }
                    }
                }
            }
        }
        return Ok(());
    }

    let tf_out = Command::new("tar")
        .arg("-tf")
        .arg(archive)
        .stdin(Stdio::null())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Failed to inspect tar archive: {e}"))?;
    if !tf_out.status.success() {
        let msg = String::from_utf8_lossy(&tf_out.stderr).trim().to_string();
        return Err(if msg.is_empty() {
            "Failed to list tar archive entries".to_string()
        } else {
            msg
        });
    }
    let tf_text = String::from_utf8_lossy(&tf_out.stdout);
    let tf_lines: Vec<&str> = tf_text.lines().collect();
    for m in &tf_lines {
        validate_archive_member(m)?;
    }

    let tvf_out = Command::new("tar")
        .arg("-tvf")
        .arg(archive)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
        .map_err(|e| format!("Failed to verify tar archive links: {e}"))?;
    if tvf_out.status.success() {
        let tvf_text = String::from_utf8_lossy(&tvf_out.stdout);
        let tvf_lines: Vec<&str> = tvf_text.lines().collect();
        for (idx, line) in tvf_lines.iter().enumerate() {
            if line.starts_with('l') {
                let member_opt = tf_lines.get(idx).copied();
                let target_opt = member_opt
                    .and_then(|m| {
                        let pat = format!(" {m} -> ");
                        line.find(&pat).map(|pos| &line[pos + pat.len()..])
                    })
                    .or_else(|| line.rsplit_once(" -> ").map(|(_, t)| t));
                if let Some(target) = target_opt {
                    if let Some(m) = member_opt {
                        check_relative_within_root(m, target)?;
                    } else {
                        validate_archive_member(target)?;
                    }
                }
            } else if line.starts_with('h') {
                if let Some((_, target)) = line.rsplit_once(" link to ") {
                    validate_archive_member(target)?;
                }
            }
        }
    }
    Ok(())
}

pub fn compress_paths(
    raw_sources: &[String],
    raw_dest_dir: &str,
    archive_name: &str,
    format: &str,
) -> Result<String, String> {
    if raw_sources.is_empty() {
        return Err("No items selected to compress".to_string());
    }
    let clean_name = archive_name.trim();
    if clean_name.is_empty()
        || clean_name == "."
        || clean_name == ".."
        || clean_name.starts_with('-')
        || clean_name.contains('/')
        || clean_name.contains('\0')
    {
        return Err("Invalid archive name".to_string());
    }
    let dest_dir = expand_path(raw_dest_dir);
    let fmt = format.trim().to_ascii_lowercase();
    let clean_low = clean_name.to_ascii_lowercase();
    let (mode, final_name) = if fmt == "zip" || clean_low.ends_with(".zip") {
        let nm = if clean_low.ends_with(".zip") {
            clean_name.to_string()
        } else {
            format!("{clean_name}.zip")
        };
        ("zip", nm)
    } else if fmt == "tar.xz" || clean_low.ends_with(".tar.xz") || clean_low.ends_with(".txz") {
        let nm = if clean_low.ends_with(".tar.xz") || clean_low.ends_with(".txz") {
            clean_name.to_string()
        } else {
            format!("{clean_name}.tar.xz")
        };
        ("tar.xz", nm)
    } else if fmt == "tar.zst" || clean_low.ends_with(".tar.zst") || clean_low.ends_with(".tzst") {
        let nm = if clean_low.ends_with(".tar.zst") || clean_low.ends_with(".tzst") {
            clean_name.to_string()
        } else {
            format!("{clean_name}.tar.zst")
        };
        ("tar.zst", nm)
    } else {
        let nm = if clean_low.ends_with(".tar.gz") || clean_low.ends_with(".tgz") {
            clean_name.to_string()
        } else {
            format!("{clean_name}.tar.gz")
        };
        ("tar.gz", nm)
    };
    let archive_path = unique_dest_path(&dest_dir.join(final_name));
    let first_src = expand_path(&raw_sources[0]);
    let base_dir = first_src.parent().unwrap_or(&dest_dir);

    let mut rel_items = Vec::with_capacity(raw_sources.len());
    for raw in raw_sources {
        let p = expand_path(raw);
        if fs::symlink_metadata(&p).is_err() {
            return Err(format!("Source not found: {}", p.display()));
        }
        let rel = p
            .strip_prefix(base_dir)
            .map(|r| r.to_string_lossy().into_owned())
            .unwrap_or_else(|_| p.to_string_lossy().into_owned());
        let safe_rel = if rel.starts_with('-') {
            format!("./{rel}")
        } else {
            rel
        };
        rel_items.push(safe_rel);
    }

    let status = match mode {
        "zip" => Command::new("zip")
            .arg("-rq")
            .arg(&archive_path)
            .arg("--")
            .args(&rel_items)
            .current_dir(base_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
        "tar.xz" => Command::new("tar")
            .arg("-cJf")
            .arg(&archive_path)
            .arg("--")
            .args(&rel_items)
            .current_dir(base_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
        "tar.zst" => Command::new("tar")
            .args(["--zstd", "-cf"])
            .arg(&archive_path)
            .arg("--")
            .args(&rel_items)
            .current_dir(base_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
        _ => Command::new("tar")
            .arg("-czf")
            .arg(&archive_path)
            .arg("--")
            .args(&rel_items)
            .current_dir(base_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output(),
    }
    .map_err(|e| format!("Failed to invoke archiver: {e}"))?;

    if !status.status.success() {
        let err_msg = String::from_utf8_lossy(&status.stderr).trim().to_string();
        return Err(if err_msg.is_empty() {
            "Archive creation failed".to_string()
        } else {
            err_msg
        });
    }

    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_str("path", &archive_path.to_string_lossy());
    out.obj_end();
    Ok(out.finish())
}

pub fn archive_extract_stem(fname: &str) -> &str {
    let lower = fname.to_ascii_lowercase();
    for ext in [
        ".tar.gz", ".tar.xz", ".tar.bz2", ".tar.zst", ".tgz", ".txz", ".tzst", ".zip", ".tar",
    ] {
        if lower.ends_with(ext) && fname.len() > ext.len() {
            let stem = &fname[..fname.len() - ext.len()];
            if !stem.is_empty() && stem != "." && stem != ".." {
                return stem;
            }
            return "extracted";
        }
    }
    "extracted"
}

pub fn extract_archive(raw_archive: &str, raw_dest_dir: Option<&str>) -> Result<String, String> {
    let archive = expand_path(raw_archive);
    if !archive.is_file() {
        return Err(format!("Archive does not exist: {}", archive.display()));
    }
    let fname = archive
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("extracted");
    let lower = fname.to_ascii_lowercase();
    let is_zip = lower.ends_with(".zip");

    // Pre-validate against Zip Slip / Tar Slip path traversal and symlink escapes.
    validate_archive_before_extract(&archive, is_zip)?;

    let parent = match raw_dest_dir.map(str::trim).filter(|s| !s.is_empty()) {
        Some(d) => expand_path(d),
        None => archive
            .parent()
            .unwrap_or_else(|| Path::new("/"))
            .to_path_buf(),
    };
    let safe_stem = archive_extract_stem(fname);
    let out_dir = unique_dest_path(&parent.join(safe_stem));
    fs::create_dir_all(&out_dir).map_err(|e| format!("Create extract dir: {e}"))?;

    let res = if is_zip {
        Command::new("unzip")
            .arg("-oq")
            .arg("--")
            .arg(&archive)
            .arg("-d")
            .arg(&out_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output()
    } else {
        Command::new("tar")
            .args(["--no-same-owner", "--no-same-permissions", "-xf"])
            .arg(&archive)
            .arg("-C")
            .arg(&out_dir)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output()
    };

    let output = match res {
        Ok(o) => o,
        Err(e) => {
            let _ = fs::remove_dir(&out_dir);
            return Err(format!("Failed to invoke extractor: {e}"));
        }
    };

    if !output.status.success() {
        let _ = fs::remove_dir(&out_dir);
        let msg = String::from_utf8_lossy(&output.stderr).trim().to_string();
        return Err(if msg.is_empty() {
            "Extraction failed".to_string()
        } else {
            msg
        });
    }

    let mut out = JsonOut::new();
    out.obj_start();
    out.kv_str("path", &out_dir.to_string_lossy());
    out.obj_end();
    Ok(out.finish())
}

pub fn copy_uri(raw_paths: &[String]) -> Result<String, String> {
    if raw_paths.is_empty() {
        return Err("No paths specified".to_string());
    }
    let mut payload = String::new();
    for raw in raw_paths {
        let p = expand_path(raw);
        let abs = fs::canonicalize(&p).unwrap_or(p);
        let enc = percent_encode_path(&abs.to_string_lossy());
        payload.push_str("file://");
        payload.push_str(&enc);
        payload.push_str("\r\n");
    }
    let mut child = Command::new("wl-copy")
        .args(["-t", "text/uri-list"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("wl-copy unavailable: {e}"))?;
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(payload.as_bytes());
    }
    let _ = child.wait();
    Ok("{\"copied\":true}".to_string())
}

pub fn copy_text(text: &str) -> Result<String, String> {
    let mut child = Command::new("wl-copy")
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("wl-copy unavailable: {e}"))?;
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(text.as_bytes());
    }
    let _ = child.wait();
    Ok("{\"copied\":true}".to_string())
}

pub fn open_path(raw_path: &str) -> Result<String, String> {
    let target = expand_path(raw_path);
    Command::new("xdg-open")
        .arg(&target)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("xdg-open failed: {e}"))?;
    Ok("{\"launched\":true}".to_string())
}

pub fn open_with(raw_path: &str, program: &str) -> Result<String, String> {
    let target = expand_path(raw_path);
    let parts: Vec<&str> = program.split_whitespace().collect();
    let Some((exe, args)) = parts.split_first() else {
        return Err("No application configured".to_string());
    };
    if exe.starts_with('-') {
        return Err("Invalid application executable".to_string());
    }
    Command::new(exe)
        .args(args)
        .arg(&target)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Launch '{exe}' failed: {e}"))?;
    Ok("{\"launched\":true}".to_string())
}

fn git_status_rank(code: &str) -> u8 {
    match code {
        "U" => 6,
        "M" => 5,
        "D" => 4,
        "R" => 3,
        "A" => 2,
        "?" => 1,
        _ => 0,
    }
}

pub fn git_status(raw_dir: &str) -> Result<String, String> {
    let dir = expand_path(raw_dir);
    if !dir.is_dir() {
        return Ok("{\"inRepo\":false}".to_string());
    }
    let Ok(top_out) = Command::new("git")
        .arg("-C")
        .arg(&dir)
        .args(["rev-parse", "--show-toplevel"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    else {
        return Ok("{\"inRepo\":false}".to_string());
    };
    if !top_out.status.success() {
        return Ok("{\"inRepo\":false}".to_string());
    }
    let top_raw = String::from_utf8_lossy(&top_out.stdout).trim().to_string();
    let repo_root = fs::canonicalize(&top_raw).unwrap_or_else(|_| PathBuf::from(&top_raw));
    let dir_canon = fs::canonicalize(&dir).unwrap_or_else(|_| dir.clone());
    let rel_prefix = dir_canon
        .strip_prefix(&repo_root)
        .ok()
        .map(|p| {
            let s = p.to_string_lossy().into_owned();
            if s.is_empty() {
                String::new()
            } else {
                format!("{s}/")
            }
        })
        .unwrap_or_default();

    let Ok(st_out) = Command::new("git")
        .arg("-C")
        .arg(&dir)
        .args(["status", "--porcelain=v1", "-b", "--untracked-files=normal"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .output()
    else {
        return Ok("{\"inRepo\":false}".to_string());
    };
    if !st_out.status.success() {
        return Ok("{\"inRepo\":false}".to_string());
    }

    let text = String::from_utf8_lossy(&st_out.stdout);
    let mut branch = String::new();
    let mut ahead = 0u64;
    let mut behind = 0u64;
    let mut dirty_count = 0u64;
    let mut entry_map: HashMap<String, &'static str> = HashMap::new();

    for line in text.lines() {
        if let Some(hdr) = line.strip_prefix("## ") {
            if let Some(rem) = hdr.strip_prefix("No commits yet on ") {
                branch = rem.trim().to_string();
            } else {
                let main_part = hdr.split("...").next().unwrap_or(hdr);
                branch = main_part
                    .split(" [")
                    .next()
                    .unwrap_or(main_part)
                    .trim()
                    .to_string();
                if let Some((_, bracket)) = hdr.split_once('[') {
                    let bracket = bracket.trim_end_matches(']');
                    for part in bracket.split(',') {
                        let pt = part.trim();
                        if let Some(n) = pt.strip_prefix("ahead ") {
                            ahead = n.parse::<u64>().unwrap_or(0);
                        } else if let Some(n) = pt.strip_prefix("behind ") {
                            behind = n.parse::<u64>().unwrap_or(0);
                        }
                    }
                }
            }
            continue;
        }
        if line.len() < 4 {
            continue;
        }
        dirty_count += 1;
        let x = line.as_bytes()[0] as char;
        let y = line.as_bytes()[1] as char;
        let code: &'static str = if x == '?' && y == '?' {
            "?"
        } else if x == 'U' || y == 'U' || (x == 'A' && y == 'A') || (x == 'D' && y == 'D') {
            "U"
        } else if x == 'R' || y == 'R' {
            "R"
        } else if x == 'D' || y == 'D' {
            "D"
        } else if x == 'A' || y == 'A' {
            "A"
        } else {
            "M"
        };

        let mut raw_rel = line[3..].trim();
        if let Some((_, after)) = raw_rel.rsplit_once(" -> ") {
            raw_rel = after.trim();
        }
        let unquoted = raw_rel.trim_matches('"');
        let scoped = if rel_prefix.is_empty() {
            unquoted
        } else if let Some(rest) = unquoted.strip_prefix(&rel_prefix) {
            rest
        } else {
            continue;
        };
        let top_seg = scoped.trim_end_matches('/').split('/').next().unwrap_or("");
        if top_seg.is_empty() {
            continue;
        }
        let cur = entry_map.get(top_seg).copied().unwrap_or("");
        if git_status_rank(code) > git_status_rank(cur) {
            entry_map.insert(top_seg.to_string(), code);
        }
    }

    let mut out = JsonOut::with_capacity(entry_map.len() * 24 + 128);
    out.obj_start();
    out.kv_bool("inRepo", true);
    out.kv_str("branch", &branch);
    out.kv_u64("ahead", ahead);
    out.kv_u64("behind", behind);
    out.kv_u64("dirtyCount", dirty_count);
    out.key("entries");
    out.obj_start();
    let mut keys: Vec<&String> = entry_map.keys().collect();
    keys.sort();
    for k in keys {
        if let Some(v) = entry_map.get(k) {
            out.kv_str(k, v);
        }
    }
    out.obj_end();
    out.obj_end();
    Ok(out.finish())
}

pub fn open_terminal(raw_dir: &str, preferred: Option<&str>) -> Result<String, String> {
    let dir = expand_path(raw_dir);
    let mut candidates: Vec<&str> = Vec::new();
    if let Some(p) = preferred
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.starts_with('-') && !s.contains('/'))
    {
        candidates.push(p);
    }
    for fb in [
        "foot",
        "kitty",
        "alacritty",
        "wezterm",
        "ghostty",
        "konsole",
        "xterm",
    ] {
        if !candidates.contains(&fb) {
            candidates.push(fb);
        }
    }

    for term in candidates {
        let mut cmd = match term {
            "foot" => {
                let mut c = Command::new("foot");
                c.arg("-D").arg(&dir);
                c
            }
            "kitty" => {
                let mut c = Command::new("kitty");
                c.arg("--directory").arg(&dir);
                c
            }
            "alacritty" => {
                let mut c = Command::new("alacritty");
                c.arg("--working-directory").arg(&dir);
                c
            }
            "wezterm" => {
                let mut c = Command::new("wezterm");
                c.args(["start", "--cwd"]).arg(&dir);
                c
            }
            other => {
                let mut c = Command::new(other);
                c.current_dir(&dir);
                c
            }
        };
        if cmd
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .is_ok()
        {
            return Ok(format!("{{\"launched\":\"{term}\"}}"));
        }
    }
    Err("No terminal emulator found".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

    fn make_temp_dir(tag: &str) -> PathBuf {
        let seq = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
        let dir =
            std::env::temp_dir().join(format!("mango_fm_ops_{tag}_{}_{seq}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("create temp dir");
        dir
    }

    #[test]
    fn archive_member_security_checks() {
        assert!(validate_archive_member("folder/file.txt").is_ok());
        assert!(validate_archive_member("a..b/c.txt").is_ok());
        assert!(validate_archive_member("/etc/passwd").is_err());
        assert!(validate_archive_member("\\Windows\\System32").is_err());
        assert!(validate_archive_member("C:evil.txt").is_err());
        assert!(validate_archive_member("../escape.txt").is_err());
        assert!(validate_archive_member("sub/../../escape.txt").is_err());
        assert!(validate_archive_member("bad\0name").is_err());

        assert!(check_relative_within_root("usr/bin/app", "../lib/libfoo.so").is_ok());
        assert!(check_relative_within_root("bin/app", "../../etc/passwd").is_err());
        assert!(check_relative_within_root("app", "/etc/passwd").is_err());
    }

    #[test]
    fn compress_rejects_flag_archive_name() {
        let res = compress_paths(&["/tmp/a".to_string()], "/tmp", "--checkpoint=1", "tar.gz");
        assert!(res.is_err());
    }

    #[test]
    fn cross_dir_copy_move_and_unique_dest() {
        let base = make_temp_dir("copy_move");
        let src_dir = base.join("src");
        let dst_dir = base.join("dst");
        fs::create_dir_all(src_dir.join("nested")).unwrap();
        fs::create_dir_all(&dst_dir).unwrap();
        fs::write(src_dir.join("hello.txt"), b"world").unwrap();
        fs::write(src_dir.join("nested/inner.txt"), b"42").unwrap();

        let srcs = vec![
            src_dir.join("hello.txt").to_string_lossy().into_owned(),
            src_dir.join("nested").to_string_lossy().into_owned(),
        ];
        copy_or_move(
            &srcs,
            &dst_dir.to_string_lossy(),
            false,
            false,
            |_, _, _| {},
        )
        .expect("copy succeeds");
        assert_eq!(fs::read(dst_dir.join("hello.txt")).unwrap(), b"world");
        assert_eq!(fs::read(dst_dir.join("nested/inner.txt")).unwrap(), b"42");

        // Second copy without overwrite gets unique "(copy)" suffix
        copy_or_move(
            &[src_dir.join("hello.txt").to_string_lossy().into_owned()],
            &dst_dir.to_string_lossy(),
            false,
            false,
            |_, _, _| {},
        )
        .expect("unique copy succeeds");
        assert!(dst_dir.join("hello (copy).txt").is_file());

        // Move removes original file
        copy_or_move(
            &[src_dir.join("hello.txt").to_string_lossy().into_owned()],
            &dst_dir.to_string_lossy(),
            true,
            true,
            |_, _, _| {},
        )
        .expect("move with overwrite succeeds");
        assert!(!src_dir.join("hello.txt").exists());
        assert_eq!(fs::read(dst_dir.join("hello.txt")).unwrap(), b"world");

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn batch_rename_swap_and_collision_and_chmod_ext() {
        let base = make_temp_dir("batch_chmod");
        let a = base.join("alpha.txt");
        let b = base.join("beta.txt");
        let c = base.join("gamma.txt");
        fs::write(&a, b"A").unwrap();
        fs::write(&b, b"B").unwrap();
        fs::write(&c, b"C").unwrap();

        // Swap cycle between alpha and beta succeeds cleanly
        let swap_res = batch_rename(&[
            (a.to_string_lossy().into_owned(), "beta.txt".to_string()),
            (b.to_string_lossy().into_owned(), "alpha.txt".to_string()),
        ])
        .expect("swap succeeds");
        assert!(swap_res.contains("\"count\":2"));
        assert_eq!(fs::read(&a).unwrap(), b"B");
        assert_eq!(fs::read(&b).unwrap(), b"A");

        // Collision with untouched gamma.txt is rejected without modifying files
        assert!(
            batch_rename(&[(a.to_string_lossy().into_owned(), "gamma.txt".to_string())]).is_err()
        );

        // Chmod octal & recursive inside subdir
        let sub = base.join("sub");
        fs::create_dir_all(&sub).unwrap();
        let f = sub.join("run.sh");
        fs::write(&f, b"#!/bin/sh\n").unwrap();
        chmod_path(&sub.to_string_lossy(), "0755", true).expect("chmod recursive");
        let mode = fs::metadata(&f).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o755);

        // Case-insensitive archive extraction naming
        assert_eq!(archive_extract_stem("ARCHIVE.ZIP"), "ARCHIVE");
        assert_eq!(archive_extract_stem("bundle.TAR.GZ"), "bundle");
        assert_eq!(archive_extract_stem("notes.txt"), "extracted");

        let _ = fs::remove_dir_all(&base);
    }
}
