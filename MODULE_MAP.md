# Module map

Distribution `tigr-process`; imports `process`, `proc_command`, `proc_windows`. No dependencies.

## Capabilities

| Task | Public API | Source |
| --- | --- | --- |
| Describe and run a command (Windows) | `ProcCommand`, `proc_run`, `proc_spawn`, `ProcChild`, `ProcResult` | `proc_command.tg`, `proc_windows.tg` |
| Quote arguments, batch files, build the environment | `proc_quote_arg`, `proc_make_command_line`, `proc_make_bat_command_line`, `proc_env_merge` | `proc_command.tg` |
| Find a program (PATH, PATHEXT, current-directory refusal) | `proc_look_plan_windows`, `proc_look_plan_unix`, `proc_look_resolve`, `proc_find_program` | `proc_command.tg`, `proc_windows.tg` |
| Go filepath rules | `proc_clean_path`, `proc_join`, `proc_split_list`, `proc_volume_len` | `proc_command.tg` |
| Parse process and host snapshots | `parse_proc_status`, `parse_proc_stat`, `parse_meminfo`, `merge_snapshots`, `parse_tasklist_csv`, `parse_macos_ps` | `process.tg` |

See the [README](README.md) for design, tests and limits.

## Source ownership

- `process.tg`: snapshot parsers (unchanged public names since 0.1.3).
- `proc_command.tg`: sans-IO core, platform neutral (Windows and Linux).
- `proc_windows.tg`: kernel32 adapter (CreateProcessW, pipes, job object); Windows x64 only.
- `tests/`: `helper.tg` (child program), `test_command.tg`, `test_spawn.tg`, `golden_runner.tg`, `golden_go/`, `golden_rust/`, `golden/` (recorded outputs), `run_tests.ps1`.

## Public API

proc_command.tg
- `class ProcCommand(program)`: `arg(a)`, `add_args(list)`, `env_set(name, value)`, `env_remove(name)`, `env_clear()`, `current_dir(dir)`, `input(bytes)`, `input_text(text)`, `limit_output(n)`, `timeout(ms)`; fields `program`, `args`, `cwd`, `max_output`, `timeout_ms`, `kill_tree`, `force_quotes`, `merge_stderr`, `show_window`
- `class ProcResult`: `started`, `error`, `timed_out`, `code`, `stdout`, `stderr`, `stdout_truncated`, `stderr_truncated`, `elapsed_ms`; `success()`, `out_text()`, `err_text()`, `status_text()`
- `proc_quote_arg(arg: str, force_quotes: bool) -> str`
- `proc_make_command_line(program: str, args: list[str], force_quotes: bool) -> str`
- `proc_make_bat_command_line(script: str, args: list[str], force_quotes: bool) -> ProcBat`; `proc_bat_arg`, `proc_is_batch(path)`
- `proc_env_merge(base: list[str], cmd: ProcCommand) -> list[str]`; `proc_env_key_order(a, b) -> int`; `proc_env_split(entry) -> list[str]`
- `proc_look_plan_windows(file, path_value, pathext_value, dot_ok) -> ProcLookPlan`; `proc_look_plan_unix(file, path_value)`; `proc_look_resolve(plan, full: list[str]) -> ProcLook`; `proc_path_exts(value)`
- `proc_clean_path(path, windows)`, `proc_join(dir, file, windows)`, `proc_split_list(value, windows)`, `proc_volume_len`, `proc_is_abs`, `proc_ext`, `proc_base`
- `class ProcBuffer(max)`: `add(chunk, n)`, `truncated()`; `proc_exit_text(code)`, `proc_utf8_text(bytes)`, `proc_utf8_bytes(text)`, `proc_hex(n)`

proc_windows.tg
- `proc_run(cmd: ProcCommand) -> ProcResult`
- `proc_spawn(cmd: ProcCommand) -> ProcChild`; `ProcChild.pump(wait_ms) -> bool`, `.wait()`, `.kill()`, `.result()`, `.drain()`
- `proc_find_program(program, path_value, allow_dot) -> ProcLook`, `proc_is_file`, `proc_full_path`, `proc_getenv`, `proc_parent_env`, `proc_os_error_text(code)`

process.tg
- `merge_snapshots`, `parse_macos_ps`, `parse_meminfo`, `parse_proc_stat`, `parse_proc_status`, `parse_tasklist_csv`, `class ProcessSnapshot`

## Dependencies

- `proc_command` imports nothing. `proc_windows` imports `proc_command` and the runtime's `mem` and `time`. kernel32 functions are declared with `@extern`.
- Extern names shared with other modules of a program (CloseHandle, CreateFileW, CreateProcessW, WaitForSingleObject, GetExitCodeProcess, ReadFile, WriteFile, DeleteFileW, GetLastError ...) use the same signatures as DaomaiUI and the viewer's file helpers.