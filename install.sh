#!/bin/bash
# Debian 13 amd64, invoked as root from a checkout.
set -euo pipefail
umask 022
cd -- "$(dirname -- "$0")"
unit=mcp-cloud-lab
app=/opt/$unit
version=v0.0.23
archive=tunnel-client-$version-linux-amd64.zip
base=https://github.com/openai/tunnel-client/releases/download/$version

[[ $EUID == 0 ]] || { echo 'Run as root.' >&2; exit 1; }
[[ -f server.py ]] || { echo 'Missing server.py in checkout.' >&2; exit 1; }

# A failed or incomplete answer must never pass for a stopped or absent service.
query() {
    local out line
    load='' active='' file_state=''
    out=$(systemctl show -p LoadState -p ActiveState -p UnitFileState "$unit") || return 1
    while IFS= read -r line; do
        case $line in
            LoadState=*) load=${line#*=} ;;
            ActiveState=*) active=${line#*=} ;;
            UnitFileState=*) file_state=${line#*=} ;;
        esac
    done <<<"$out"
    [[ -n $load && -n $active ]]
}
stopped() { query && [[ $active == inactive || $active == failed ]]; }

preflight() {
    local enabled code=0
    query || { echo "Cannot read the state of $unit. Refusing to continue." >&2; exit 1; }
    if [[ $active == active ]]; then
        echo "Already active. To reinstall, first run systemctl stop $unit" >&2
        exit 1
    fi
    enabled=$(systemctl is-enabled "$unit" 2>/dev/null) || code=$?
    case "$active/$load/$file_state/$enabled/$code" in
        inactive/not-found//not-found/4|failed/not-found//not-found/4) was_enabled=no ;;
        inactive/loaded/disabled/disabled/1|failed/loaded/disabled/disabled/1) was_enabled=no ;;
        inactive/loaded/enabled/enabled/0|failed/loaded/enabled/enabled/0) was_enabled=yes ;;
        *) echo "Unsupported state of $unit: $active, $load, ${enabled:-unknown}. Refusing to continue." >&2
           exit 1 ;;
    esac
}
preflight

mode=
persistent=no
case "$*" in
    "--admin --persistent") mode=--admin; persistent=yes ;;
    --admin) mode=--admin ;;
    "") ;;
    *) echo "Usage: bash install.sh [--admin [--persistent]]" >&2; exit 1 ;;
esac
unit_file=/etc/systemd/system/$unit.service
if [[ $persistent == no && -e $unit_file ]]; then
    echo "Remove the persistent service before running a temporary trial." >&2
    exit 1
fi

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    bubblewrap ca-certificates curl procps python3-venv unzip sudo

tmp=$(mktemp -d)
credentials=$(mktemp /run/mcp-cloud-lab.XXXXXXXX)
trap 'rm -rf -- "$tmp"; rm -f -- "$credentials"' EXIT
(
    cd "$tmp"
    curl -fsSL --retry 3 -O "$base/$archive" -O "$base/SHA256SUMS.txt"
    awk -v file="$archive" '$2 == file' SHA256SUMS.txt | sha256sum --check -
    unzip -p "$archive" tunnel-client > client
)

# Validate both inputs before changing the account, its privileges or an existing install.
read -r -p 'Tunnel ID: ' tunnel </dev/tty
[[ $tunnel =~ ^tunnel_([a-z0-9]{4}_)?[a-z0-9]{32}$ ]] || { echo 'Invalid tunnel ID.' >&2; exit 1; }
read -rs -p 'OpenAI runtime API key (hidden): ' key </dev/tty
printf '\n'
[[ $key =~ ^[a-zA-Z0-9_.-]+$ ]] || { echo 'Invalid key format.' >&2; exit 1; }
printf 'CONTROL_PLANE_API_KEY=%s\n' "$key" > "$credentials"
unset key

# Keep the previous files on disk until readiness. The copy includes the old key.
paths=("$app" "/etc/$unit" "$unit_file")
# An external target cannot be restored from a backup of the link.
for path in "${paths[@]}" "/etc/$unit/tunnel.env"; do
    [[ ! -L $path ]] || { echo "Refusing to replace symbolic link: $path" >&2; exit 1; }
done
grant=/etc/sudoers.d/99-mcp-cloud-lab-$unit
new_grant=no
new_enablement=no
ready=no
# The state may have changed during the downloads and prompts.
preflight
backup=$(mktemp -d /opt/.mcp-cloud-lab.XXXXXXXX)
trap 'rm -rf -- "$tmp" "$credentials" "$backup"' EXIT
for path in "${paths[@]}"; do
    if [[ -e $path ]]; then cp -a --parents -- "$path" "$backup"; fi
done

finish() {
    local status=$? path restored=yes halted=yes
    trap '' INT TERM HUP
    set +e
    rm -rf -- "$tmp" "$credentials"
    if [[ $ready == no ]]; then
        echo 'Installation failed. Restoring the previous state.' >&2
        systemctl stop "$unit" 2>/dev/null
        stopped || halted=no
        # A grant or enablement that predates this run stays in place.
        if [[ $new_grant == yes ]]; then rm -f -- "$grant" || restored=no; fi
        if [[ $new_enablement == yes ]]; then systemctl disable --quiet "$unit" || restored=no; fi
        if [[ $halted == yes ]]; then
            for path in "${paths[@]}"; do
                rm -rf -- "$path" || restored=no
                if [[ -e $backup$path ]]; then mv -T -- "$backup$path" "$path" || restored=no; fi
            done
            systemctl daemon-reload || restored=no
        else
            echo "Cannot confirm that $unit stopped. It may still be running, so its files were not replaced." >&2
            restored=no
        fi
        if [[ $restored == no ]]; then
            echo "Rollback incomplete. Check $unit and $grant. Previous files not yet restored are in $backup" >&2
            exit "$status"
        fi
        if [[ -e $unit_file ]]; then
            echo "Previous service restored but stopped. Start it with systemctl start $unit" >&2
        fi
    fi
    rm -rf -- "$backup"
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP

install -d -m 755 "$app"
install -m 755 "$tmp/client" "$app/tunnel-client"
install -m 644 server.py "$app/server.py"
python3 -m venv "$app/venv"
python=$app/venv/bin/python
"$python" -m pip install --disable-pip-version-check -q 'mcp==1.29.0'
"$app/tunnel-client" --version
# Check user namespaces and the shell before starting the tunnel.
# DynamicUser forces RestrictSUIDSGID, which blocks bubblewrap's openat2 on Debian 13.
systemd-sysusers - <<'USERS'
u mcp-cloud-lab - "LAB MCP" /nonexistent /usr/sbin/nologin
USERS
[[ $(getent passwd "$unit") == "$unit:"*:/nonexistent:/usr/sbin/nologin && $(id -u "$unit") != 0 ]] ||
    { echo "Unexpected service account: $unit" >&2; exit 1; }
service=(-p User="$unit" -p Group="$unit" -p MemoryMax=512M -p TasksMax=128 -p CPUQuota=100%)
if [[ $mode == --admin ]]; then
    echo "Admin mode grants persistent unrestricted sudo to $unit."
    if [[ ! -e $grant && ! -L $grant ]]; then new_grant=yes; fi
    bash ./sudo-access.sh "$unit"
else
    service+=(-p NoNewPrivileges=yes -p ProtectHome=yes -p ProtectSystem=strict
              -p PrivateTmp=yes -p RemoveIPC=yes)
fi
systemd-run --wait --pipe --collect "${service[@]}" "$python" -I "$app/server.py" ${mode:+"$mode"} --check

lifetime=temporary
if [[ $persistent == yes ]]; then
    lifetime=persistent
    printf 'CONTROL_PLANE_TUNNEL_ID=%s\n' "$tunnel" >> "$credentials"
    install -d -m 700 "/etc/$unit"
    install -m 600 "$credentials" "/etc/$unit/tunnel.env"
    install -m 644 "$unit.service" "$unit_file"
    systemd-analyze verify "$unit_file"
    systemctl daemon-reload
    systemctl start "$unit.service"
else
    # Type=exec waits until systemd has read the environment file and started the binary.
    systemd-run --unit="$unit" --collect -p Type=exec "${service[@]}" \
        -p RuntimeDirectory="$unit" -p WorkingDirectory="/run/$unit" \
        -p EnvironmentFile="$credentials" \
        "$app/tunnel-client" run --control-plane.tunnel-id "$tunnel" \
        --health.listen-addr 127.0.0.1:0 --health.url-file "/run/$unit/health-url" \
        --mcp.command "$python -I $app/server.py${mode:+ $mode}"
fi
rm -f -- "$credentials"

for attempt in {1..45}; do
    systemctl is-active --quiet "$unit" || break
    if [[ -s /run/$unit/health-url ]]; then
        url=$(<"/run/$unit/health-url")
        if [[ $url =~ ^http://127\.0\.0\.1:[0-9]+/?$ ]] &&
           curl --noproxy '*' -fs --max-time 2 "${url%/}/readyz" >/dev/null; then
            if [[ $persistent == yes ]]; then
                if [[ $was_enabled == no ]]; then new_enablement=yes; fi
                systemctl enable "$unit.service"
            fi
            ready=yes
            echo "READY  $unit ($lifetime). Stop with systemctl stop $unit"
            exit 0
        fi
    fi
    sleep 1
done
echo "Tunnel not ready. Inspect locally with journalctl -u $unit -n 30 --no-pager" >&2
exit 1
