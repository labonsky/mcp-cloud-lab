"""Transient, unprivileged Bash tool for a personal MCP tunnel."""

import os
import selectors
import subprocess
import sys
import time
from tempfile import TemporaryDirectory

from mcp.server.fastmcp import FastMCP
from mcp.types import ToolAnnotations

server = FastMCP("LAB shell test")
TIMEOUT = 30
MAX_OUTPUT = 65536


def execute(command: str, directory: str) -> dict[str, int | str]:
    if os.geteuid() == 0:
        raise PermissionError("Run as an unprivileged user.")

    # The tunnel and server share a UID. Give Bash its own /proc and hide /run.
    args = [
        "/usr/bin/bwrap", "--unshare-user", "--disable-userns", "--unshare-pid",
        "--cap-drop", "ALL", "--new-session", "--die-with-parent",
        "--ro-bind", "/", "/", "--proc", "/proc", "--dev", "/dev",
        "--tmpfs", "/run", "--bind", directory, "/tmp", "--chdir", "/tmp",
        "/bin/bash", "--noprofile", "--norc", "-c", command,
    ]
    output = {"stdout": bytearray(), "stderr": bytearray()}
    deadline = time.monotonic() + TIMEOUT
    remaining = MAX_OUTPUT
    with subprocess.Popen(
        args, env={"PATH": "/usr/bin:/bin", "HOME": "/tmp", "LANG": "C.UTF-8"},
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ) as process, selectors.DefaultSelector() as streams:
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
            process.kill()
            code = 125 if isinstance(error, OverflowError) else 124
            output["stderr"].extend(b"\nOutput limit exceeded" if code == 125 else b"\nTimed out")
    return {"exit_code": code, **{k: v.decode(errors="replace") for k, v in output.items()}}


@server.tool(annotations=ToolAnnotations(
    readOnlyHint=False, destructiveHint=True, openWorldHint=True, idempotentHint=False,
))
def run_shell(command: str) -> dict[str, int | str]:
    """Run arbitrary Bash as an unprivileged user with network access.

    Each call starts a new shell in the same private /tmp for this server process.
    Visible host files are read-only. Stops after 30 seconds or 64 KiB of output.
    """
    return execute(command, workdir)


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lab-mcp-") as workdir:
        if sys.argv[1:] == ["--check"]:
            result = execute('test "$EUID" -ne 0 && echo ok > probe && cat probe', workdir)
            if result["exit_code"] or result["stdout"] != "ok\n":
                sys.exit(f"Bash check failed: {result}")
            print("PASS  unprivileged Bash write and read")
        else:
            server.run(transport="stdio")
