// bench: the three numbers of tests/linux/test_adapter.tg for Rust's std::process (for the README table)
use std::process::{Command, Stdio};
use std::time::Instant;

fn main() {
    let t0 = Instant::now();
    for _ in 0..200 {
        let _ = Command::new("/bin/true").status();
    }
    println!("rust std::process: spawn + wait of /bin/true: {} us each", t0.elapsed().as_micros() / 200);
    let t1 = Instant::now();
    let out = Command::new("/bin/sh").arg("-c").arg("head -c 20000000 /dev/zero").output().unwrap();
    println!("rust std::process: 20 MB captured: {} ms ({} bytes)", t1.elapsed().as_millis(), out.stdout.len());
    let t2 = Instant::now();
    let _ = Command::new("/bin/sh").arg("-c").arg("head -c 100000000 /dev/zero").stdout(Stdio::null()).status();
    println!("rust std::process: 100 MB discarded (Stdio::null): {} ms", t2.elapsed().as_millis());
}
