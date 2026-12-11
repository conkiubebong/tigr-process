# tigr-process

Start a program and collect what it prints, on Windows, with the exact argument
quoting, environment and PATH rules of Rust `std::process` and Go `os/exec`;
plus pure parsers for process and host snapshots.

* `proc_command`: the sans-IO core. Command builder, Windows command-line and
  batch-file quoting, environment merge, PATH / PATHEXT look-up, bounded output,
  exit-status text. No system call: it builds and tests on Windows and Linux.
* `proc_windows`: the adapter that runs a command (`proc_run`) or starts it for
  polling (`proc_spawn`): pipes drained while the child runs, a timeout that
  also ends the child's own children, a null or file-fed standard input.
* `process`: the parsers of Linux `/proc` text, Windows `tasklist` CSV and macOS
  `ps` (unchanged since 0.1.3, every name still works).

Licensed under MIT or Apache-2.0. The ported behaviour comes from Rust and Go,
see "Origin" and `LICENSE-UPSTREAM`.

## Capabilities

Install with `daomai install tigr-process`. Imports: `process`, `proc_command`,
`proc_windows`. No dependencies. Verified on Windows x64 (everything) and Linux
x64 (`process`, `proc_command`; see "Limits").

| Task | Public API | Source |
| --- | --- | --- |
| Describe a command: program, arguments, environment changes, directory, input, timeout, output bound | `ProcCommand` (`arg`, `add_args`, `env_set`, `env_remove`, `env_clear`, `current_dir`, `input`, `input_text`, `limit_output`, `timeout`) | `proc_command.tg` |
| Run it and get the outcome | `proc_run`, `proc_spawn`, `ProcChild` (`pump`, `wait`, `kill`, `result`), `ProcResult` | `proc_windows.tg` |
| Quote arguments for CreateProcess | `proc_quote_arg`, `proc_make_command_line` | `proc_command.tg` |
| Run `.bat` / `.cmd` safely through cmd.exe | `proc_make_bat_command_line`, `proc_bat_arg`, `proc_is_batch` | `proc_command.tg` |
| Child environment: merge, case-insensitive names, sorted block | `proc_env_merge`, `proc_env_key_order`, `proc_env_split` | `proc_command.tg` |
| Find a program like `exec.LookPath` | `proc_look_plan_windows`, `proc_look_plan_unix`, `proc_look_resolve`, `proc_find_program`, `proc_path_exts` | `proc_command.tg`, `proc_windows.tg` |
| Paths as Go's `filepath` | `proc_clean_path`, `proc_join`, `proc_split_list`, `proc_ext`, `proc_base`, `proc_is_abs` | `proc_command.tg` |
| Bounded capture, exit text | `ProcBuffer`, `proc_exit_text` | `proc_command.tg` |
| Parse snapshots | `parse_proc_status`, `parse_proc_stat`, `parse_meminfo`, `merge_snapshots`, `parse_tasklist_csv`, `parse_macos_ps`, `ProcessSnapshot` | `process.tg` |

## Example

```tigr
from proc_command import ProcCommand, ProcResult
from proc_windows import proc_run

cmd: ProcCommand = ProcCommand("cmd").arg("/c").arg("echo").arg("hello world").timeout(5000)
r: ProcResult = proc_run(cmd)
if r.success():
    print(r.out_text())
else:
    print(r.error, r.status_text())
```

Build it with `daomai build app.tg -o app.exe` (the adapter calls kernel32, so
it needs a native build, not `daomai run`). `r.started` is False when the
program could not be created and `r.error` says why (`program not found`, or the
system's text such as `The directory name is invalid. (os error 267)`).

```tigr
# several children at once: start them, then pump each in turn
a: ProcChild = proc_spawn(ProcCommand("tool").arg("one"))
b: ProcChild = proc_spawn(ProcCommand("tool").arg("two"))
live_a: bool = True
live_b: bool = True
while live_a or live_b:
    if live_a:
        live_a = a.pump(5)
    if live_b:
        live_b = b.pump(5)
```

## Design

The module follows Go's small surface and Rust's careful Windows rules, and keeps
the decisions apart from the system calls.

* **No shell.** The program is started by CreateProcessW, never through
  `cmd /c`, except a `.bat` / `.cmd`, which needs cmd.exe and then gets Rust's
  hardened quoting (the CVE-2024-24576 "BatBadBut" fix: `"` doubled, `%` and CR
  neutralised, line breaks and `"` `^` `%` in the script name refused).
* **Exact quoting.** `proc_quote_arg` quotes an argument when it is empty or
  holds a space or tab, doubles a backslash only in front of a `"` or the
  closing quote, and escapes every `"`. The program name is always quoted
  (Rust). Verified three ways: Go's `syscall.EscapeArg` on 830 strings, a round
  trip through `CommandLineToArgvW` of 130 arguments, and the same 56 commands
  run by Rust and by Go.
* **Look-up like `LookPath`.** PATH with PATHEXT, current directory first, and
  a hit that exists only relative to the current directory is refused
  (`LOOK_DOT`; Go's `ErrDot`, the "program in the current folder" attack) unless
  the caller asks for it. The look-up is a plan (the files to test, in order)
  plus a resolver, so the core never touches the file system and runs on Linux.
* **Own environment block.** The child's environment is the caller's changed by
  `env_set` / `env_remove` / `env_clear` in order, names compared ignoring case,
  sorted as CreateProcess requires and passed as a block. The caller's own
  environment is never modified (an earlier private version set and restored
  process variables).
* **Bounded, drained output.** Standard output and error are pipes read every
  few milliseconds. At most `max_output` bytes (default 1 MiB) of each are kept;
  the rest is read and dropped, so a chatty child never blocks and memory stays
  bounded; `stdout_truncated` says so. Go and Rust have no limit.
* **Input through a file.** A big standard input goes to the child through a
  temporary file, so writing it can never deadlock against output (Go and Rust
  use a thread). No input means a null device: the child reads end-of-file.
* **Timeouts that work.** `timeout_ms` ends the child (`TerminateProcess`) and,
  with `kill_tree` (default), its children (a job object). Only a timeout or
  `kill()` does this; a normal exit leaves a daemon the child started alone
  (adb's server). This is Go's `CommandContext` plus `wait-timeout`'s
  `wait_timeout`, with the tree kill neither has.
* **Single thread.** There is no thread in Tigr, so `proc_run` polls. For many
  children use `proc_spawn` and `pump`.
* **Results are values.** Nothing raises for a failed start or a bad exit code.

### Differences from Go and Rust (on purpose)

| | Go | Rust | tigr-process |
| --- | --- | --- | --- |
| program name in the command line | as given, quoted if it has a space | always quoted | always quoted (Rust) |
| search for the program | PATH, PATHEXT, cwd first with `ErrDot` | child PATH, app dir, system dirs, `.exe` only | Go's |
| `.bat` / `.cmd` | plain CreateProcess (unsafe args) | cmd.exe with hardened quoting | Rust's |
| cleared environment | adds `SYSTEMROOT` | stays empty | stays empty (Rust) |
| relative program with a working directory | relative to the directory | relative to the caller's | relative to the caller's (Rust) |
| output | unbounded | unbounded | bounded, `truncated` flag |
| kill on timeout | the process | the process | the process and its children |

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai <daomai.exe>] [-Linux] [-Go] [-Rust] [-Record]
```

Result on Windows 11 with daomai 0.2.4: `process_probe` passes; `test_command`
909 checks; `test_spawn` 84 checks; with `-Linux` the same `test_command` runs
909 checks as a linux-x64 program in WSL Debian; golden comparison: 56 commands
identical to Rust `std::process` (+ `wait-timeout`), 45 identical to Go `os/exec`
(the 11 others are Windows batch and cleared-environment cases that Go handles
differently, marked SKIP in `tests/golden/go.txt`). `-Go` and `-Rust` rebuild the
two drivers (`tests/golden_go`, `tests/golden_rust`) and check they still give
the recorded `tests/golden/*.txt`; `-Record` rewrites them. The helper program
`tests/helper.tg` is built by the tests with daomai. `tests/test_proc_stat.tg`
(the snapshot parser's Linux capture test) still needs `tests/reference_proc_stat.py`
run on Linux and is not part of `run_tests.ps1`.

## Performance

Measured with `tests/bench_spawn.tg` on the development PC: a trivial child
starts and finishes in 54 ms (almost all of it the child's own start-up); 20 MB
of output is captured in 0.76 s (26 MB/s, limited by the child printing it and
by the bytes being stored as `list[int]`) and drained and discarded in 0.43 s
when `max_output` is small.

## Limits

* The spawner is Windows only. The Tigr toolchain has no Linux system-call or
  libc interface yet (no `fork`/`execve`/`pipe`), so `proc_run` cannot exist on
  Linux; `proc_command` is complete for it (argument list, PATH look-up through
  `proc_look_plan_unix`, environment merge) and tested there. A Linux adapter
  can be added without changing any name here.
* Captured bytes are `list[int]` (8 bytes each); keep `max_output` modest.
* A grandchild that keeps the output pipe open is not waited for after the child
  exits; output it writes later is lost (Go would wait for it unless
  `WaitDelay` is set).
* `which` crate: only its PATH / PATHEXT ideas were used; the look-up follows
  Go, which the `which` crate does not (it has no current-directory refusal).

## Origin

Behaviour ported (rules, not code copied verbatim; Tigr is another language) from:

* Rust standard library, `std::process::Command` on Windows: `append_arg`,
  `make_command_line`, `append_bat_arg`, `make_bat_command_line`, `make_envp`
  (rust-lang/rust, `library/std/src/sys/process/windows.rs`, `sys/args/windows.rs`,
  master, December 2026). MIT OR Apache-2.0.
* Go 1.27.4 `os/exec` (`lp_windows.go`, `lp_unix.go`), `syscall.EscapeArg`,
  `makeCmdLine`, `createEnvBlock`, `path/filepath` (`Clean`, `Join`, `SplitList`,
  `volumeNameLen`). BSD-3-Clause.
* `wait-timeout` 0.2.1 (alexcrichton/wait-timeout), MIT OR Apache-2.0: timeout
  wait and kill.
* `which` 6.0.3 (harryfei/which-rs), MIT: PATH / PATHEXT search ideas.

The upstream license texts are in `LICENSE-UPSTREAM`.

## Consumers

At release time the only importers of `process` are the module's own tests. The
private DaoMaiViewPhone-Tigr port uses `proc_command` and `proc_windows`.

## Breaking changes

None. 0.2.0 adds two imports (`proc_command`, `proc_windows`); `process` is
unchanged.
### Snapshot parsers (`process`)

Import each symbol with `from process import <name>`.

| API | Behavior |
| --- | --- |
| `ProcessSnapshot()` | Create an empty snapshot with `pid`, `process_name`, resident and virtual memory in bytes, CPU ticks, total and available host memory in bytes, and `error_line`. |
| `parse_proc_status(source)` | Read `Pid`, `VmRSS` and `VmSize` from Linux status text. |
| `parse_proc_stat(source)` | Read PID and the complete parenthesized command name, then add user and system CPU ticks if both values and their sum fit a signed integer. |
| `parse_meminfo(source)` | Read `MemTotal` and `MemAvailable` and return byte counts. |
| `merge_snapshots(process, host)` | Combine process identity and counters from the first argument with host memory fields from the second. Prefer the first nonzero `error_line`. |
| `parse_tasklist_csv(source, wanted_name="")` | Read PID, process name and resident bytes from the first matching Windows CSV row. An empty filter accepts any name. |
| `parse_macos_ps(source, wanted_name="")` | Read PID, command name and resident bytes from the first matching macOS snapshot row. An empty filter accepts any name. |

Release verification covers Windows x64 and Linux x64. macOS snapshot parsing is exercised with fixture text on those hosts. To verify current-source Linux `stat` parsing, run `python3 tests/reference_proc_stat.py SCRATCH_DIR` on Linux and pass that directory to `tests/test_proc_stat.tg`. The fixture captures only its own process.



