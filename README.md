# mcp-cloud-lab

Run arbitrary Bash commands through a private OpenAI tunnel and measure ChatGPT Work approval prompts. Keep the tunnel restricted to your own workspace. Anyone who can invoke the tool can issue commands, read visible files and reach network services.

## Debian 13 amd64 setup

Create a [tunnel](https://platform.openai.com/settings/organization/tunnels) linked to the ChatGPT workspace. Create a [restricted runtime key](https://platform.openai.com/settings/organization/api-keys) with Tunnels Read and Use in the same organization. Enter both values only at the terminal prompts.

For a new installation, use a root terminal with Git installed. Stop any previous instance from a separate session before reinstalling.

- For persistent administration, run `bash install.sh --admin --persistent` from a verified checkout. This enables root access through sudo and starts the tunnel at boot. Keep a separate way to log in.
- For a temporary sandbox trial, use the following command.

```bash
bash -c 'set -e; d=$(mktemp -d); trap "rm -rf -- \"$d\"" EXIT; git clone -q --depth 1 https://github.com/labonsky/mcp-cloud-lab.git "$d"; bash "$d/install.sh"'
```

- Installs bubblewrap, Python venv support, curl, CA certificates and unzip. Verifies the OpenAI client ZIP against the release checksums and installs under `/opt/mcp-cloud-lab`.
- The trial starts one temporary systemd service under the dedicated non-login account `mcp-cloud-lab`. The account persists across reboots. Debian 13 systemd blocks the `openat2` call required by Bubblewrap when using `DynamicUser=yes`. The root-only key file in `/run` is removed after startup. The running client retains the key in memory.
- The installer checks unprivileged Bash before requesting credentials. Wait for `READY`, then connect the tunnel in ChatGPT Plugins. Refresh the tool definition if it still lists three fixed commands. Readiness alone does not verify tool discovery or approval behavior.
- Stop the trial with `systemctl stop mcp-cloud-lab` or reboot. Rerun the same command to start again. To uninstall after stopping, remove `/opt/mcp-cloud-lab`, delete the dedicated account with `userdel mcp-cloud-lab` and revoke the dedicated key. Shared Debian packages remain installed.

## Persistent service

- The system unit runs as the dedicated account after network startup. It retries 10 seconds after an unexpected exit. An explicit stop stays in effect until the next start or reboot.
- The installer stores both connection values in root-only `/etc/mcp-cloud-lab/tunnel.env` (0600). Keep this file private. The current service can read credentials through sudo.
- Check `systemctl is-enabled mcp-cloud-lab`, `systemctl is-active mcp-cloud-lab` and, as root, `curl -fsS "$(cat /run/mcp-cloud-lab/health-url)/readyz"`. If startup fails, inspect the journal locally. A readiness timeout leaves the persistent unit enabled for retries.
- Restart from a separate terminal with `systemctl restart mcp-cloud-lab`. This disconnects active tool calls.
- To disable startup and disconnect, run `systemctl disable --now mcp-cloud-lab`. Before reverting to a trial, remove `/etc/systemd/system/mcp-cloud-lab.service` and `/etc/mcp-cloud-lab/tunnel.env`, then run `systemctl daemon-reload`. Revoke the dedicated key if retiring the tunnel.

## Optional host administration

The sudo rules persist after it stops, even if a later installation step fails. Each rule grants unrestricted passwordless sudo to **every session** of that account. Anyone able to issue commands through the tunnel can act as root on enabled hosts and read credentials. Refresh the ChatGPT plugin tools when changing the server version.

From a verified checkout on the relevant machine:

- On LAB run `sudo bash sudo-access.sh labonsky`. This affects local and SSH logins, including Tailscale SSH.
- On the VPS stop the previous trial, then run `bash install.sh --admin` as root. The installer configures sudo for `mcp-cloud-lab`, runs Bash directly on the host and tests `sudo -n -k /usr/bin/id -u` before connecting. Bash starts as the service account. Use explicit `sudo -n` for privileged commands.
- The helper checks syntax, refuses to overwrite a different file and removes a newly installed rule if verification fails. Keep an existing administrator session open until verified.

To revoke, stop the tunnel and run the matching command as root on each host. Check for any separately started privileged jobs. Stopping the service or removing the rule does not reverse prior changes.

- LAB: `rm -- /etc/sudoers.d/99-mcp-cloud-lab-labonsky && visudo -c`
- VPS: `rm -- /etc/sudoers.d/99-mcp-cloud-lab-mcp-cloud-lab && visudo -c`

After removing any persistent unit, run the installer without flags to return to the sandbox.

## Default shell behavior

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
