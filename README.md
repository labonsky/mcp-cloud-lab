# mcp-cloud-lab

Run Bash from ChatGPT Work through a private OpenAI tunnel on Debian 13 amd64. Follow the [installation, Tailscale SSH and recovery guide](https://labonsky.com/applications/mcp-cloud-lab).

**Admin mode gives every tool caller root access on the VPS and, when configured, LAB.** Keep independent administrator access. The sudo rules apply to every session of the selected accounts and survive service shutdown.

From a reviewed checkout in a VPS root terminal, choose one mode. Stop an existing instance first.

| Command | Mode |
|---|---|
| `bash install.sh` | Temporary Bubblewrap sandbox with read-only host files and shared networking |
| `bash install.sh --admin` | Temporary host shell with persistent passwordless sudo |
| `bash install.sh --admin --persistent` | Host administration with automatic startup and root-only connection settings |

An existing unit must be inactive or failed and either enabled or disabled. On a first installation, the installer also accepts a missing unit (`not-found`) with no boot setting. The installer exits before making changes if systemd reports any other state. After installing packages and downloading the client, it asks for the tunnel ID and API key. It checks their format before granting sudo. The admin self-test runs after the grant. Persistent mode starts the service and enables it at boot only once it is ready.

If a later step fails or you press Ctrl-C, the installer stops the service, removes a sudo rule or boot enablement it added and restores the previous app files, settings and unit. A rule or enablement that existed before the run stays. If it cannot confirm that the service stopped, it still removes the new rule but leaves the files in place and reports an incomplete rollback. A restored service remains stopped until you run `systemctl start mcp-cloud-lab`. Installed packages and the service account remain. If rollback is incomplete, the message names the root-only directory under `/opt` that holds the previous files. It can contain the old key. After SIGKILL or power loss, look for `/opt/.mcp-cloud-lab.*` and check the sudo rule yourself.

For LAB access, run `sudo bash sudo-access.sh labonsky` on LAB and apply the guide’s tailnet rules. The helper accepts only the project login and service account.

- Wait for readiness, refresh plugin tools and verify `run_shell` with `id -un`. Use explicit `sudo -n` in admin mode.
- Each call starts fresh Bash in a shared temporary workspace. Limits are 30 seconds and 64 KiB of combined output.
- Commands can return 124 or 125 themselves. MCP adds `Timed out` for its own timeout (124) or `Output limit exceeded` for its output limit (125). On either limit, admin mode sends SIGKILL to the local command session, including sudo children. Detached sessions and remote jobs can continue. Check state before retrying. Run long writes as monitored jobs outside that session.
- Stop a trial with `systemctl stop mcp-cloud-lab`. For persistent access use `systemctl disable --now mcp-cloud-lab`. Follow [revocation steps](https://labonsky.com/applications/mcp-cloud-lab#revoke-access) on both hosts before returning to sandbox mode.
