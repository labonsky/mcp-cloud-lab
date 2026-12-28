"""Small stdio MCP server for testing ChatGPT tool approvals on Debian 13."""

import os
import subprocess
from tempfile import TemporaryDirectory
from typing import Literal

from mcp.server.fastmcp import FastMCP
from mcp.types import ToolAnnotations

server = FastMCP("LAB shell test")
Command = Literal["id -u", "printf 'ok' > probe", "cat probe"]


@server.tool(annotations=ToolAnnotations(readOnlyHint=False, destructiveHint=True,
                                         openWorldHint=False))
def run_shell(command: Command) -> dict[str, int | str]:
    """Run one of three Bash commands in a private temporary directory.

    The printf command creates or overwrites probe. Use cat in the same
    server process to verify its contents. No sudo or SSH.
    """
    if os.geteuid() == 0:
        raise PermissionError("Run as an unprivileged user.")
    result = subprocess.run(
        ["/bin/bash", "--noprofile", "--norc", "-c", command],
        cwd=workdir,
        env={"PATH": "/usr/bin:/bin"},
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=5,
    )
    return {"exit_code": result.returncode, "stdout": result.stdout, "stderr": result.stderr}


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lab-mcp-") as workdir:
        server.run(transport="stdio")
