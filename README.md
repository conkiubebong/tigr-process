# tigr-process

Start programs, capture their output and list running processes on Windows and Linux, with Rust- and Go-compatible argument quoting, PATH lookup, bounded output, timeouts and process-tree kill.

## Install

```
daomai install tigr-process
```

## Quick start

```tigr
from proc_command import ProcCommand, ProcResult
from proc_linux import proc_run   # or proc_windows on Windows

cmd = ProcCommand("git").arg("--version").timeout(5000)
r = proc_run(cmd)
if r.success():
    print(r.out_text())
```

## API

### `ProcCommand(program: str)`
Build a command. Chain `.arg()`, `.add_args()`, `.env_set()`, `.env_remove()`, `.current_dir()`, `.input_text()`, `.limit_output()`, `.timeout()`.

### `ProcResult`
Returned by `proc_run`. Fields: `started`, `timed_out`, `code`, `stdout`, `stderr`, `elapsed_ms`, `signal`, `core_dumped`.

### `ProcResult.success() -> bool`
True when started, finished in time, exit code 0.

### `ProcResult.out_text() -> str`
stdout as a UTF-8 string (lossy).

### `ProcResult.err_text() -> str`
stderr as a UTF-8 string (lossy).

### `proc_run(cmd: ProcCommand) -> ProcResult`
Run a command, wait for it to finish, return its result. Available from `proc_linux` and `proc_windows`.

### `ProcInfo`
One entry from `list_processes()`. Fields: `pid`, `name`, `exe`, `parent_pid`, `memory_bytes`, `kernel_ms`, `user_ms`.

### `list_processes() -> list[ProcInfo]`
Enumerate all running processes. Windows only (`proc_win_list`).

### `list_pids() -> list[int]`
Return every live PID. Windows only.

### `ProcessSnapshot`
Parsed process or host counters from `/proc` or tasklist text. Fields: `pid`, `rss_bytes`, `virtual_bytes`, `cpu_ticks`, `process_name`.

### `parse_proc_status(source: str) -> ProcessSnapshot`
Parse a Linux `/proc/self/status` snapshot without opening files.

### `parse_proc_stat(source: str) -> ProcessSnapshot`
Parse a Linux `/proc/self/stat` snapshot.

### `parse_tasklist_csv(source: str, wanted_name: str) -> ProcessSnapshot`
Parse Windows `tasklist /FO CSV` output.

### `merge_snapshots(process: ProcessSnapshot, host: ProcessSnapshot) -> ProcessSnapshot`
Combine per-process and host-wide counters.

## Platform support

| Platform | Status |
|----------|--------|
| Windows x64 | ✅ |
| Linux x64 | ✅ |
| Android ARM64 | ❌ |

## License
MIT or Apache-2.0 — see LICENSE files.
