#!/usr/bin/env python3
"""Check real per-stream descriptors, independently of Gleam's test runner."""

import contextlib
import errno
import itertools
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parent.parent


def run_case(beam_dir, attached, redirect, outer_deadline):
    with contextlib.ExitStack() as stack:
        case_dir = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=beam_dir)))
        master, slave = pty.openpty()
        stack.callback(os.close, master)
        stack.callback(os.close, slave)
        descriptors = []
        for fd, is_tty in enumerate(attached):
            if is_tty:
                descriptors.append(slave)
            elif redirect == "pipe":
                read_fd, write_fd = os.pipe()
                stack.callback(os.close, read_fd)
                stack.callback(os.close, write_fd)
                descriptors.append(read_fd if fd == 0 else write_fd)
            else:
                descriptors.append(stack.enter_context(tempfile.TemporaryFile()))

        env = dict(
            os.environ, TERM="xterm", TTY_TEST_DIR=str(case_dir),
            ERL_CRASH_DUMP=str(case_dir / "erl_crash.dump"),
        )
        # Bound VM resources even on high-core-count hosts.
        command = [
            "erl", "+S", "2:2", "+SDcpu", "1", "+SDio", "1",
            "-noshell", "-pa", str(beam_dir),
            str(ROOT / "build/dev/erlang/gleam_stdlib/ebin"),
            "-eval", "tty_ffi_contract_probe:pty_check(), halt().",
        ]
        process = subprocess.Popen(
            command, stdin=descriptors[0], stdout=descriptors[1],
            stderr=descriptors[2], env=env, cwd=case_dir,
        )
        output = bytearray()
        deadline = min(time.monotonic() + 15, outer_deadline)
        try:
            while process.poll() is None:
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"PTY case {attached}/{redirect} timed out")
                if (case_dir / "ready").exists():
                    (case_dir / "go").touch()
                # Drain the PTY so startup diagnostics can never block the VM.
                readable, _, _ = select.select([master], [], [], 0.02)
                if readable:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError as error:
                        if error.errno != errno.EIO:
                            raise
            if process.returncode:
                raise AssertionError(
                    f"PTY case {attached}/{redirect} exited {process.returncode}: "
                    f"{output.decode(errors='replace')}"
                )
            report = (case_dir / "result").read_text()
            version, native, fallback, legacy, *_ = report.splitlines()
            expected = " ".join(str(value).lower() for value in attached)
            assert native == expected and fallback == expected, (
                f"OTP {version}, {attached}/{redirect}: expected {expected}\n{report}"
            )
            print(f"OTP {version}: {redirect} {expected}", flush=True)
            if version == "26" and all(attached):
                print(f"OTP 26 legacy option-only detection: {legacy}", flush=True)
        finally:
            if process.poll() is None:
                process.kill()
            process.wait(timeout=5)


def main():
    outer_deadline = time.monotonic() + 100
    # Keep compiler output and reports in this checkout, and always remove them.
    with tempfile.TemporaryDirectory(prefix=".tty-pty-", dir=ROOT) as directory:
        beam_dir = Path(directory)
        subprocess.run(
            ["erlc", "-Werror", "-o", str(beam_dir),
             str(ROOT / "src/tty_ffi.erl"),
             str(ROOT / "test/tty_ffi_contract_probe.erl")],
            check=True, timeout=30, cwd=beam_dir,
        )
        for attached in itertools.product([False, True], repeat=3):
            run_case(beam_dir, attached, "file", outer_deadline)
        for redirected in range(3):
            run_case(
                beam_dir, tuple(fd != redirected for fd in range(3)), "pipe",
                outer_deadline,
            )
        run_case(beam_dir, (False, False, False), "pipe", outer_deadline)


def terminate(_signum, _frame):
    raise SystemExit("PTY checks terminated")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, terminate)
    main()
