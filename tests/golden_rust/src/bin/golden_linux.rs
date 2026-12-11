// Golden driver for tigr-process on Linux: runs tests/linux/cases.txt with Rust's std::process
// (and the wait-timeout crate for the timeouts) and prints one line per case in the format of
// tests/linux/golden_runner.tg.
//
//   cargo build --release --target x86_64-unknown-linux-musl
//   env -i PATH=/usr/bin:/bin DMV_PARENT="parent value" golden_linux tests/linux/cases.txt
use std::io::{Read, Write};
use std::os::unix::process::ExitStatusExt;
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
    let data = std::fs::read_to_string(&a[1]).unwrap();
    for line in data.lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        let words: Vec<&str> = line.split(' ').collect();
        let (name, prog) = (words[0], words[1]);
        let mut cmd = Command::new(prog);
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
            } else if let Some(d) = o.strip_prefix("stdinrep:") {
                let (h, n) = d.split_once(':').unwrap();
                stdin = Some(unhex(h).repeat(n.parse().unwrap()));
            } else if let Some(t) = o.strip_prefix("timeout:") {
                timeout = Some(t.parse().unwrap());
            }
            i += 1;
        }
        i += 1;
        while i < words.len() {
            use std::os::unix::ffi::OsStringExt;
            cmd.arg(std::ffi::OsString::from_vec(unhex(words[i])));
            i += 1;
        }
        cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
        let feed = stdin.as_ref().map_or(false, |d| !d.is_empty());
        cmd.stdin(if feed { Stdio::piped() } else { Stdio::null() });
        let mut child = match cmd.spawn() {
            Ok(c) => c,
            Err(e) => {
                println!("{}: START-ERROR errno={}", name, e.raw_os_error().unwrap_or(-1));
                continue;
            }
        };
        let writer = if feed {
            let data = stdin.unwrap();
            let mut si = child.stdin.take().unwrap();
            Some(std::thread::spawn(move || {
                let _ = si.write_all(&data);
            }))
        } else {
            None
        };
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
        if status.is_none() {
            println!("{}: TIMEOUT", name);
            // do not wait for readers: a grandchild may hold the pipes
            continue;
        }
        if let Some(w) = writer {
            let _ = w.join();
        }
        let out = t1.join().unwrap();
        let err = t2.join().unwrap();
        let s = status.unwrap();
        match s.signal() {
            Some(sig) => println!("{}: exit=-1 sig={} out={} err={}", name, sig, summary(&out), summary(&err)),
            None => println!("{}: exit={} sig=0 out={} err={}", name, s.code().unwrap(), summary(&out), summary(&err)),
        }
    }
}
