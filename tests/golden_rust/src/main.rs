// Golden driver for tigr-process: runs tests/cases.txt with Rust's
// std::process (and the wait-timeout crate for the timeouts) and prints one line
// per case in the format of tests/golden_runner.tg.
//
//   cargo run -- <helper.exe> <cases.txt>
use std::io::{Read, Write};
use std::process::{Command, Stdio};
use std::time::Duration;
use wait_timeout::ChildExt;

fn unhex(h: &str) -> Vec<u8> {
    if h == "~" {
        return Vec::new();
    }
    (0..h.len() / 2).map(|i| u8::from_str_radix(&h[2 * i..2 * i + 2], 16).unwrap()).collect()
}

fn fnv(b: &[u8]) -> u32 {
    let mut h = 2166136261u32;
    for &x in b {
        h = (h ^ x as u32).wrapping_mul(16777619);
    }
    h
}

fn esc(b: &[u8]) -> String {
    let mut s = String::from("\"");
    for &x in b {
        match x {
            b'"' => s.push_str("\\\""),
            b'\\' => s.push_str("\\\\"),
            b'\n' => s.push_str("\\n"),
            b'\r' => s.push_str("\\r"),
            32..=126 => s.push(x as char),
            _ => s.push_str(&format!("\\x{:02x}", x)),
        }
    }
    s.push('"');
    s
}

fn summary(b: &[u8]) -> String {
    if b.len() <= 4000 {
        esc(b)
    } else {
        format!("len={} fnv={:08x}", b.len(), fnv(b))
    }
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    let helper = &a[1];
    let data = std::fs::read_to_string(&a[2]).unwrap();
    for line in data.lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let words: Vec<&str> = line.split(' ').collect();
        let (name, mode) = (words[0], words[1]);
        let prog = if mode == "NOPROGRAM" {
            "dmv-no-such-program".to_string()
        } else if mode == "BATCH" {
            std::path::Path::new(helper).parent().unwrap().join("args.cmd").to_string_lossy().to_string()
        } else {
            helper.clone()
        };
        let mut cmd = Command::new(&prog);
        if mode != "NOPROGRAM" && mode != "BATCH" {
            cmd.arg(mode);
        }
        let mut stdin: Option<Vec<u8>> = None;
        let mut timeout: Option<u64> = None;
        let mut i = 2;
        while i < words.len() && words[i] != "--" {
            let o = words[i];
            if let Some(r) = o.strip_prefix("env:set:") {
                let (k, v) = r.split_once(':').unwrap();
                cmd.env(k, String::from_utf8(unhex(v)).unwrap());
            } else if let Some(k) = o.strip_prefix("env:rm:") {
                cmd.env_remove(k);
            } else if o == "env:clear" {
                cmd.env_clear();
            } else if let Some(d) = o.strip_prefix("cwd:") {
                cmd.current_dir(String::from_utf8(unhex(d)).unwrap());
            } else if let Some(d) = o.strip_prefix("stdin:") {
                stdin = Some(unhex(d));
            } else if let Some(t) = o.strip_prefix("timeout:") {
                timeout = Some(t.parse().unwrap());
            }
            i += 1;
        }
        i += 1;
        while i < words.len() {
            cmd.arg(String::from_utf8(unhex(words[i])).unwrap());
            i += 1;
        }
        cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
        cmd.stdin(if stdin.is_some() { Stdio::piped() } else { Stdio::null() });
        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(_) => {
                println!("{}: START-ERROR", name);
                continue;
            }
        };
        let writer = stdin.map(|data| {
            let mut si = child.stdin.take().unwrap();
            std::thread::spawn(move || {
                let _ = si.write_all(&data);
            })
        });
        let mut so = child.stdout.take().unwrap();
        let mut se = child.stderr.take().unwrap();
        let t1 = std::thread::spawn(move || {
            let mut v = Vec::new();
            let _ = so.read_to_end(&mut v);
            v
        });
        let t2 = std::thread::spawn(move || {
            let mut v = Vec::new();
            let _ = se.read_to_end(&mut v);
            v
        });
        let status = match timeout {
            Some(ms) => match child.wait_timeout(Duration::from_millis(ms)).unwrap() {
                Some(s) => Some(s),
                None => {
                    child.kill().unwrap();
                    child.wait().unwrap();
                    None
                }
            },
            None => Some(child.wait().unwrap()),
        };
        if let Some(w) = writer {
            let _ = w.join();
        }
        let out = t1.join().unwrap();
        let err = t2.join().unwrap();
        match status {
            None => println!("{}: TIMEOUT", name),
            Some(s) => println!("{}: exit={} out={} err={}", name, s.code().unwrap_or(0) as u32, summary(&out), summary(&err)),
        }
    }
}
