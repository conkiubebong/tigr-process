# tigr-process

Start a program and collect what it prints, on Windows and on Linux, with the exact
argument, environment and PATH rules of Rust `std::process` and Go `os/exec`; plus pure
parsers for process and host snapshots.

* `proc_command`: the sans-IO core. Command builder, Windows command-line and
  batch-file quoting, environment merge, PATH / PATHEXT look-up, bounded output,
  exit-status text. No system call: it builds and tests on Windows and Linux.
* `proc_windows`: the adapter that runs a command (`proc_run`) or starts it for
  polling (`proc_spawn`): pipes drained while the child runs, a timeout that
  also ends the child's own children, a null or file-fed standard input.
* `proc_linux` (0.3.0): the same API on Linux x86-64, over the module
  [tigr-posix](https://github.com/conkiubebong/tigr-posix): `posix_spawn` (or `fork` +
  `execve`), pipes drained with `poll`, input fed in pieces, a timeout that kills the
  child's whole process tree, exact exit status including the signal that ended the child.
* `process`: the parsers of Linux `/proc` text, Windows `tasklist` CSV and macOS
  `ps` (unchanged since 0.1.3, every name still works).

Licensed under MIT or Apache-2.0. The ported behaviour comes from Rust and Go,
see "Origin" and `LICENSE-UPSTREAM`.

## Capabilities

Install with `daomai install tigr-process`. Imports: `process`, `proc_command`,
`proc_windows`, `proc_linux`. Depends on `tigr-posix` (used by `proc_linux` only; Windows programs
never load it). Verified on Windows x64 (everything except `proc_linux`) and Linux x64
(everything except `proc_windows`; WSL2 Debian 13). Build a Linux program with
`daomai build app.tg --target=linux-x64`; choose the adapter by the import (`from proc_linux import
proc_run` on Linux, `from proc_windows import proc_run` on Windows: the compiler cannot pick by target).

| Task | Public API | Source |
| --- | --- | --- |
| Describe a command: program, arguments, environment changes, directory, input, timeout, output bound | `ProcCommand` (`arg`, `add_args`, `env_set`, `env_remove`, `env_clear`, `current_dir`, `input`, `input_text`, `limit_output`, `timeout`) | `proc_command.tg` |
| Run it and get the outcome | `proc_run`, `proc_spawn`, `ProcChild` (`pump`, `wait`, `kill`, `result`), `ProcResult` | `proc_windows.tg`, `proc_linux.tg` |
| Quote arguments for CreateProcess | `proc_quote_arg`, `proc_make_command_line` | `proc_command.tg` |
| Run `.bat` / `.cmd` safely through cmd.exe | `proc_make_bat_command_line`, `proc_bat_arg`, `proc_is_batch` | `proc_command.tg` |
| Child environment: merge, case-insensitive names, sorted block (Windows); case-sensitive, sorted by byte (Unix, Rust's `execve` block) | `proc_env_merge`, `proc_env_key_order`, `proc_env_split`, `proc_env_merge_unix` | `proc_command.tg` |
| Find a program like `exec.LookPath` | `proc_look_plan_windows`, `proc_look_plan_unix`, `proc_look_resolve`, `proc_find_program`, `proc_path_exts` | `proc_command.tg`, `proc_windows.tg`, `proc_linux.tg` |
| Paths as Go's `filepath` | `proc_clean_path`, `proc_join`, `proc_split_list`, `proc_ext`, `proc_base`, `proc_is_abs` | `proc_command.tg` |
| Bounded capture, exit text (`exit code: 3` on Windows, `exit status: 3` / `signal: 9 (SIGKILL)` on Linux) | `ProcBuffer`, `proc_exit_text`, `proc_signal_name`, `ProcResult.status_text` | `proc_command.tg` |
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
it needs a native build, not `daomai run`). On Linux the same program with
`from proc_linux import proc_run` is built with `daomai build app.tg --target=linux-x64 -o app`
and `r.status_text()` reads `exit status: 3` or `signal: 9 (SIGKILL)`; besides `r.code` there are
`r.signal` (the signal that ended the child, then `code` is -1), `r.core_dumped` and
`r.os_error` (the errno of a failed start: 2 not found, 13 permission denied...). `r.started` is False when the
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

### Linux (`proc_linux`)

* **No shell.** `posix_spawn` (or `fork` + `execve` when the file is not an ELF binary or a `#!`
  script, see tigr-posix: the FFI would otherwise bind the compatibility `posix_spawn` that runs
  such a file through `/bin/sh`). A text file without `#!` is `ENOEXEC` as in Go (Rust's
  `execvp` would quietly run it with `sh`). `argv[0]` is the name as given.
* **A real exec error, not a guess.** The spawn reports `ENOENT`, `EACCES`, `ENOTDIR`, `E2BIG`... as
  the errno of the failed `execve` or `chdir`, so `started` is False and `error` reads
  `No such file or directory (os error 2)` (Rust's text); a bare name that is not on `PATH` is
  `program not found` (`os_error` 2). Go's `LookPath` rules (`./x` refused, relative PATH entries
  refused, a directory or a non-executable file skipped) are checked name by name against `exec.LookPath`
  on a fixture, for an absolute and for a relative `PATH`.
* **Environment.** Unchanged: the child inherits the caller's environment as it is (`environ`). Changed
  by `env_set` / `env_remove` / `env_clear`: the block is built from the caller's variables
  and the changes, names compared exactly, sorted by name (Rust). The look-up uses the child's `PATH`.
* **Output and input without threads.** One `poll(2)` over the two output pipes and, while input is left,
  the input pipe (non-blocking, 64 KiB pieces); it wakes when data arrives or a pipe closes, and
  looks at the child at least every 50 ms. A child that never reads its input just stops the feeding
  (`SIGPIPE` is ignored in the caller for this, as Rust's runtime does; the child still gets the default).
* **Trees die with the timeout.** With `kill_tree` (default) the child leads a process group, and a
  timeout or `kill()` stops every level of descendants (including one that called `setsid`) before sending
  `SIGKILL`, so nothing escapes (`posix_kill_tree`). Go and Rust kill only the child, and the pipes it
  shared with a grandchild keep `Wait` blocked; here the timeout case `timeout-grandchild-holds-pipe` ends
  at the deadline. The price: the child is not in the terminal's foreground group (Ctrl-C does not reach
  it); set `cmd.kill_tree = False` to keep the caller's group.
* **The child starts clean:** empty signal mask, `SIGPIPE` at its default, only descriptors 0 to 2 (the
  `fds-clean` case), standard input from `/dev/null` unless given.
* **Exact status.** `code` for an exit, `signal` and `core_dumped` for a death by signal. The reaped
  child is never left a zombie, even after a failed start or a kill; descriptors do not leak
  (checked over 240 runs).
* **Large heaps do not slow spawning.** `posix_spawn` shares memory until `exec`: 0.9 ms with a 96 MB
  heap against 3.4 ms for `fork`. `proc_use_fork(True)` selects the fork path (used by the tests, which run
  the whole golden set both ways).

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
| Linux: working directory | sets `PWD` in the child | does not | does not (Rust); `sh -c pwd` after `cwd` prints the real path |
| Linux: text file without `#!` | `ENOEXEC` | runs it with `sh` (libc `execvp`) | `ENOEXEC` (Go) |
| Linux: environment block | caller's order, changes appended | sorted | sorted (Rust) |
| Linux: look-up PATH after `env_set("PATH", ...)` | the caller's `PATH` | the child's | the child's (Rust) |
| Linux: a grandchild holding the output pipe at a timeout | `Wait` blocks until it ends (without `WaitDelay`) | joins the readers: blocks | the whole tree is killed |

## Tests

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_tests.ps1 [-Daomai <daomai.exe>] [-Linux] [-Go] [-Rust] [-Record]
```

Result on Windows 11 with daomai 0.2.4: `process_probe` passes; `test_unix_core` 23 checks; `test_command`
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

Linux (`-Linux`, or `tests\linux\run_linux.ps1 -Posix <tigr-posix folder> [-Go] [-Rust] [-Record]`, WSL2 Debian 13,
glibc 2.41): `test_unix_core` 23 checks; the **90 cases** of `tests/linux/cases.txt` (arguments with every
awkward byte, 11 exit codes, output streams to 900 KB, standard input to 1 MiB, early close and ignored
input, 14 environment cases, working directory, 10 start failures, five signals, four timeouts including a
grandchild holding the pipe, clean descriptors / signal mask / `SIGPIPE`) run **identically to Rust 1.100
`std::process`** (90 of 90) and to **Go 1.27 `os/exec`** (89 of 90; the one difference is Go setting `PWD`),
once through `posix_spawn` and once through the fork path; `proc_find_program` identical to
`exec.LookPath` on 22 names with an absolute and with a relative `PATH`; `test_adapter` **71 checks**
(result fields, start errors, no shell, output limits, merged stderr, timeouts, process groups and
trees including a `setsid` grandchild, inherited signal mask, descriptor and zombie leaks over 240 runs,
8 MiB through `cat` both ways, eight children in parallel, `kill()`, environment, speed). The Go driver
is `tests/golden_go/linux`, the Rust driver `tests/golden_rust/src/bin/golden_linux.rs` (built for
`x86_64-unknown-linux-musl` with rust-lld, no C toolchain); their output is recorded in
`tests/linux/golden/`. Not tested: running as root, macOS, Android, aarch64, other distributions.

## Performance

Measured with `tests/bench_spawn.tg` on the development PC: a trivial child
starts and finishes in 54 ms (almost all of it the child's own start-up); 20 MB
of output is captured in 0.76 s (26 MB/s, limited by the child printing it and
by the bytes being stored as `list[int]`) and drained and discarded in 0.43 s
when `max_output` is small.

Linux (WSL2, same machine, `tests/linux/test_adapter.tg`, `tests/golden_go/bench`,
`tests/golden_rust/src/bin/bench_linux.rs`):

| | tigr-process | Go `os/exec` | Rust `std::process` |
| --- | --- | --- | --- |
| spawn + wait of `/bin/true` | 1.4 to 1.6 ms | 1.1 ms | 1.4 ms |
| capture 20 MB of output | 200 ms (100 MB/s) | 91 ms | 40 ms |
| 100 MB of output drained and discarded | 63 to 108 ms (through the pipe, `max_output` 1000) | 23 ms (to `/dev/null`) | 29 ms (to `/dev/null`) |
| 8 MiB through `cat` (input and output) | 116 to 147 ms | not measured | not measured |

The capture speed is the cost of storing bytes as `list[int]` (an `append` is about 9 ns in the
Linux back end); the spawn cost is `posix_spawn` itself.

## Limits

* Adapters: `proc_windows` (Windows x64) and `proc_linux` (Linux x86-64, glibc 2.29 or newer,
  needs tigr-posix). macOS and Android: not implemented, not tested. `proc_linux` is single
  threaded and uses `poll` with a 50 ms look-at-the-child interval; the exit of a child whose pipes a
  grandchild still holds open is noticed within 50 ms.
* On Linux a run needs `fork` once per child, so the caller must be single threaded (every Tigr
  program is).
* The Linux back end of DaoMai 0.2.4 leaves the process exit status at 0 after an uncaught error:
  the Linux tests print and check `passed=N failed=0` (see tigr-posix, compiler gaps).
* Captured bytes are `list[int]` (8 bytes each); keep `max_output` modest.
* A grandchild that keeps the output pipe open is not waited for after the child
  exits; output it writes later is lost (Go would wait for it unless
  `WaitDelay` is set). Same on Linux.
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
* Linux (0.3.0): Go `syscall/exec_linux.go` and `os/exec` (`lp_unix.go`, `exec.go`; BSD-3-Clause):
  the fork and exec sequence, `LookPath`, `ErrDot`; Rust `std::sys::process::unix` (`common.rs`,
  `unix.rs`) and `ExitStatus` formatting: environment block, signal mask and `SIGPIPE` reset in the child,
  the exit status text; read in 2026-12 from the repositories.
* `wait-timeout` 0.2.1 (alexcrichton/wait-timeout), MIT OR Apache-2.0: timeout
  wait and kill.
* `which` 6.0.3 (harryfei/which-rs), MIT: PATH / PATHEXT search ideas.

The upstream license texts are in `LICENSE-UPSTREAM`.

## Consumers

At release time the only importers of `process`, `proc_command` and `proc_windows` outside this
repository are the private DaoMaiViewPhone-Tigr port (`core/adb/client_windows.tg` uses `ProcCommand`,
`ProcResult`, `proc_run`; `core/adb/os_windows.tg` uses `proc_utf8_text`). No other `tigr-*` module
under `E:\github` imports them. 0.3.0 only adds names (below), so none of them needs a change.

## Breaking changes

None. 0.3.0 adds the import `proc_linux` and, to `proc_command.tg`, additions only:
`ProcResult.signal`, `core_dumped`, `os_error`, `unix` (default 0, False, 0, False: `status_text()` of a
Windows result is unchanged), `proc_signal_name`, `proc_env_merge_unix`, `ProcBuffer.add_ints`; and the dependency on
`tigr-posix`. 0.2.0 added two imports (`proc_command`, `proc_windows`); `process` is unchanged.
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



