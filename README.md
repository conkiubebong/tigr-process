# tigr-process

Safe, pure-Tigr parsers for bounded process and host snapshots. The API is
inspired by Rust `sysinfo` and Go `gopsutil`, but has no runtime dependency and
does not execute commands or inspect another process by itself.

Platform adapters capture text such as Linux `/proc/self/status`,
`/proc/self/stat`, `/proc/meminfo`, Windows `tasklist /FO CSV` or macOS
`ps -axo pid=,rss=,comm=`, then pass it to this module. The parser never starts
those commands itself.
Unavailable or unparsed numeric fields remain `0`. Treat a zero value as ambiguous when zero is also a valid measurement.

## Capabilities

Install `tigr-process` with `daomai install tigr-process` and import `process`. There are no external module dependencies. Release verification covers Windows x64 and Linux x64.

| Task | Public API | Source |
| --- | --- | --- |
| Read process ID and resident or virtual memory from Linux status text | `parse_proc_status`, `ProcessSnapshot` | `process.tg` |
| Read the full Linux command name and CPU ticks, and merge host memory totals | `parse_proc_stat`, `parse_meminfo`, `merge_snapshots` | `process.tg` |
| Find a matching process name or PID in a captured Windows or macOS listing | `parse_tasklist_csv`, `parse_macos_ps` | `process.tg` |

Pass captured text from the application. From the current source, Linux `stat` accepts names containing whitespace, colons and parentheses. It reports zero for missing or out-of-range counters. Windows and macOS RSS conversions guard the KiB-to-byte multiplication. A zero numeric field can indicate missing data. macOS parsing is tested using fixture text.

## Install and example

```sh
daomai install tigr-process
```

Save as `app.tg` and run `daomai run app.tg`. The distribution exposes `process.tg` as `process` and has no module dependencies.

```tigr
from process import ProcessSnapshot, parse_proc_status

snapshot: ProcessSnapshot = parse_proc_status("Pid: 1234\nVmRSS: 2048 kB\n")
assert snapshot.pid == 1234
print(snapshot.rss_bytes)
```

The example prints `2097152`. In the source checkout, run `daomai run --strict --path . tests/process_probe.tg` to test all three snapshot formats.

The module is intended for local diagnostics and resource reporting. It does
not implement traffic automation, credential handling or process injection.

`parse_tasklist_csv` returns the first matching process name, PID and resident
memory from the standard five-column CSV output. A zero PID means no match or
malformed input.

`parse_macos_ps` returns the first matching PID, command name and resident
memory from a bounded macOS snapshot. All acquisition and permissions remain
with the caller.

Licensed under MIT or Apache-2.0.
## API reference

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


## Module map

See [MODULE_MAP.md](MODULE_MAP.md) for source ownership, public API signatures and import/dependency edges.

