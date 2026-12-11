# Module map

## Capabilities

Install `tigr-process` with `daomai install tigr-process` and import `process`. There are no external module dependencies. Release verification covers Windows x64 and Linux x64.

| Task | Public API | Source |
| --- | --- | --- |
| Read process ID and resident or virtual memory from Linux status text | `parse_proc_status`, `ProcessSnapshot` | `process.tg` |
| Read the full Linux command name and CPU ticks, and merge host memory totals | `parse_proc_stat`, `parse_meminfo`, `merge_snapshots` | `process.tg` |
| Find a matching process name or PID in a captured Windows or macOS listing | `parse_tasklist_csv`, `parse_macos_ps` | `process.tg` |

Pass captured text from the application. From the current source, Linux `stat` accepts names containing whitespace, colons and parentheses, with bounded decimal counters. A zero numeric field can indicate missing data. macOS parsing is tested using fixture text.

See the [consumer example](README.md#install-and-example).

Generated from the current .tg source tree for **tigr-process**.

- Distribution/import identifiers: `process`

## Source ownership

- `process.tg`

## Public API

- `process.tg` — `merge_snapshots(process: ProcessSnapshot, host: ProcessSnapshot)`
- `process.tg` — `parse_macos_ps(source: str, wanted_name: str = "")`
- `process.tg` — `parse_meminfo(source: str)`
- `process.tg` — `parse_proc_stat(source: str)`
- `process.tg` — `parse_proc_status(source: str)`
- `process.tg` — `parse_tasklist_csv(source: str, wanted_name: str = "")`

## Dependencies

- No import edges found.
