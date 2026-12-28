#!/bin/bash
# Run as root on the machine that owns the account.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
[[ $EUID == 0 ]] || { echo "Run as root." >&2; exit 1; }
case "$*" in
    "labonsky"|"mcp-cloud-lab") ;;
    *) echo "Usage: bash sudo-access.sh labonsky|mcp-cloud-lab" >&2; exit 1 ;;
esac
account=$1
id "$account" >/dev/null
file=/etc/sudoers.d/99-mcp-cloud-lab-$account
visudo -cq
tmp=$(mktemp /etc/sudoers.d/.mcp-cloud-lab.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
printf '%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$account" > "$tmp"
chmod 0440 "$tmp"
visudo -cqf "$tmp"
created=no
if [[ -L $file || -e $file ]]; then
    [[ ! -L $file && -f $file ]] && cmp -s "$tmp" "$file" ||
        { echo "Refusing to overwrite $file" >&2; exit 1; }
else
    ln -T "$tmp" "$file"
    created=yes
fi
if ! visudo -cq || [[ $(runuser -u "$account" -- sudo -n -k /usr/bin/id -u) != 0 ]]; then
    if [[ $created == yes ]]; then rm -f -- "$file"; fi
    echo "Sudo verification failed for $account" >&2
    exit 1
fi
echo "PASS  $account can use passwordless sudo"
echo "Revoke as root: rm -- $file && visudo -c"
