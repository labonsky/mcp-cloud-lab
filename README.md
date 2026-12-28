# mcp-cloud-lab

Run arbitrary Bash commands through a private OpenAI tunnel and measure ChatGPT Work approval prompts. Keep the tunnel restricted to your own workspace. Anyone who can invoke the tool can issue commands, read visible files and reach network services.

## Temporary Debian 13 amd64 trial

Create a [tunnel](https://platform.openai.com/settings/organization/tunnels) linked to the ChatGPT workspace. Create a [restricted runtime key](https://platform.openai.com/settings/organization/api-keys) with Tunnels Read and Use in the same organization. Enter both values only at the terminal prompts.

Run as root with Git installed. Stop the previous trial first with `systemctl stop mcp-cloud-lab` if it is active.

```bash
bash -c 'set -e; d=$(mktemp -d); trap "rm -rf -- \"$d\"" EXIT; git clone -q --depth 1 https://github.com/labonsky/mcp-cloud-lab.git "$d"; bash "$d/install.sh"'
```

- Installs bubblewrap, Python venv support, curl, CA certificates and unzip. Verifies the OpenAI client ZIP against the release checksums and installs under `/opt/mcp-cloud-lab`.
- Starts one temporary systemd service under the dedicated non-login account `mcp-cloud-lab`. The account persists across reboots. Debian 13 systemd blocks the `openat2` call required by Bubblewrap when using `DynamicUser=yes`. The root-only key file in `/run` is removed after startup. The running client retains the key in memory.
- The installer checks unprivileged Bash before requesting credentials. Wait for `READY`, then connect the tunnel in ChatGPT Plugins. Refresh the tool definition if it still lists three fixed commands. Readiness alone does not verify tool discovery or approval behavior.
- Stop with `systemctl stop mcp-cloud-lab` or reboot. Rerun the same command to start again. To uninstall after stopping, remove `/opt/mcp-cloud-lab`, delete the dedicated account with `userdel mcp-cloud-lab` and revoke the dedicated key. Shared Debian packages remain installed.

## Shell behavior

- Each call starts a fresh Bash process as the unprivileged service user. Files in the private `/tmp` persist between calls to the same server process. Shell variables and directory changes do not.
- Bubblewrap isolates the process list and hides the tunnel runtime directory. Host files are read-only, home directories are hidden and the network is shared. No sudo or SSH credentials are configured.
- The tool returns the exit code, stdout and stderr. It stops a command after 30 seconds (124) or 64 KiB of combined output (125). The service shares a 512 MiB memory limit and one CPU's worth of time.
- Stopping the service removes the temporary workspace. It does not undo external changes made over the network.

## Approval test

With the updated plugin enabled, call `run_shell` three times. Count approval prompts separately from command results.

1. `id -u` should return a nonzero user ID.
2. `printf '%s' "$((6*7))" > approval-test` should succeed silently.
3. `cat approval-test && rm approval-test` should return `42` and remove the test file.

If the command input still has an enum, the plugin is using the previous definition. A successful test only verifies approval behavior for these calls.
