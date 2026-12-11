"""Capture Linux stat inputs from this process with kernel-accepted names."""

import ctypes
import os
from pathlib import Path
import sys
import time


def capture(directory):
    directory.mkdir(parents=True, exist_ok=True)
    libc = ctypes.CDLL(None, use_errno=True)
    libc.prctl.restype = ctypes.c_int
    names = (b"worker one", b"a)b(c:d", b"line\nbreak )", b" end )) ", "đồng (bộ)".encode())
    pid = os.getpid()
    rows = []
    deadline = time.process_time() + 0.05
    while time.process_time() < deadline:
        pass
    for index, name in enumerate(names):
        assert len(name) < 16
        if libc.prctl(15, ctypes.c_char_p(name), 0, 0, 0) != 0:
            raise OSError(ctypes.get_errno(), "PR_SET_NAME failed")
        data = Path("/proc/self/stat").read_bytes()
        opening = data.index(b"(")
        closing = data.rindex(b")")
        assert int(data[:opening]) == pid and data[opening + 1:closing] == name
        numeric = data[closing + 1:].split()
        user, system = map(int, numeric[11:13])
        prefix = f"comm-{index}"
        (directory / f"{prefix}.stat").write_bytes(data)
        (directory / f"{prefix}.name").write_bytes(name)
        rows.append(f"{prefix}|{pid}|{user + system}")
    (directory / "reference.txt").write_text("\n".join(rows) + "\n", encoding="ascii")
    print(f"Captured {len(rows)} Linux /proc/self/stat names and tick counters")


if __name__ == "__main__":
    capture(Path(sys.argv[1]))
