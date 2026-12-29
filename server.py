"""Transient Bash tool for a personal MCP tunnel."""

import os
import selectors
import signal
import subprocess
import sys
import time
from tempfile import TemporaryDirectory

from mcp.server.fastmcp import FastMCP
from mcp.types import ToolAnnotations

server = FastMCP("LAB shell test")
TIMEOUT = 30
MAX_OUTPUT = 65536
ADMIN = "--admin" in sys.argv[1:]


def stop_command(pid: int) -> bool:
    # The unreaped session leader reserves this ID. A local timeout(1) wrapper
    # can create another process group, and killpg can miss sudo children.
    if ADMIN:
        try:
            helper = subprocess.Popen(
                ["/usr/bin/sudo", "-n", "/usr/bin/pkill", "-KILL", "-s", str(pid)],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            if helper.wait(timeout=2) == 0:
                return True
        except subprocess.TimeoutExpired:
            try:
                helper.kill()
            except OSError:
                pass
        except OSError:
            pass
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except PermissionError:
        return False
    return not ADMIN


def execute(command: str, directory: str) -> dict[str, int | str]:
    if os.geteuid() == 0:
        raise PermissionError("Run as an unprivileged user.")

    shell = ["/bin/bash", "--noprofile", "--norc", "-c", command]
    args = shell if ADMIN else [
        "/usr/bin/bwrap", "--unshare-user", "--disable-userns", "--unshare-pid",
        "--cap-drop", "ALL", "--new-session", "--die-with-parent",
        "--ro-bind", "/", "/", "--proc", "/proc", "--dev", "/dev",
        "--tmpfs", "/run", "--bind", directory, "/tmp", "--chdir", "/tmp",
        *shell,
    ]
    output = {"stdout": bytearray(), "stderr": bytearray()}
    deadline = time.monotonic() + TIMEOUT
    remaining = MAX_OUTPUT
    process = subprocess.Popen(
        args, cwd=directory, start_new_session=True,
        env={"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "HOME": directory if ADMIN else "/tmp",
             "LANG": "C.UTF-8"},
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    # Popen.__exit__ would wait indefinitely if privileged cleanup failed.
    with process.stdout, process.stderr, selectors.DefaultSelector() as streams:
        streams.register(process.stdout, selectors.EVENT_READ, "stdout")
        streams.register(process.stderr, selectors.EVENT_READ, "stderr")
        try:
            while streams.get_map():
                wait = deadline - time.monotonic()
                if wait <= 0:
                    raise TimeoutError
                for stream, _ in streams.select(wait):
                    block = os.read(stream.fd, 8192)
                    if not block:
                        streams.unregister(stream.fd)
                        continue
                    output[stream.data].extend(block[:remaining])
                    remaining -= len(block)
                    if remaining < 0:
                        raise OverflowError
            code = process.wait(timeout=max(0, deadline - time.monotonic()))
        except (TimeoutError, subprocess.TimeoutExpired, OverflowError) as error:
            stopped = stop_command(process.pid)
            try:
                process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                stopped = False
            code = 125 if isinstance(error, OverflowError) else 124
            output["stderr"].extend(b"\nOutput limit exceeded" if code == 125 else b"\nTimed out")
            if not stopped:
                output["stderr"].extend(b"\nCleanup incomplete. Check for running commands before retrying.")
    return {"exit_code": code, **{k: v.decode(errors="replace") for k, v in output.items()}}


@server.tool(annotations=ToolAnnotations(
    readOnlyHint=False, destructiveHint=True, openWorldHint=True, idempotentHint=False,
))
def run_shell(command: str) -> dict[str, int | str]:
    """Run Bash with network access. Admin mode permits unrestricted passwordless sudo.

    Each call starts a new shell in a shared temporary working directory.
    The default sandbox has read-only host files. Limits are 30 seconds and 64 KiB.
    """
    return execute(command, workdir)


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lab-mcp-") as workdir:
        if "--check" in sys.argv[1:]:
            result = execute('test "$EUID" -ne 0 && echo ok > probe && cat probe', workdir)
            if result["exit_code"] or result["stdout"] != "ok\n":
                sys.exit(f"Bash check failed: {result}")
            print("PASS  Bash write and read as non-root")
            if ADMIN:
                check = execute("sudo -n -k /usr/bin/id -u", workdir)
                if check["exit_code"] or check["stdout"] != "0\n":
                    sys.exit(f"Admin check failed: {check}")
                print("PASS  admin mode sudo")
        else:
            server.run(transport="stdio")
