#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Ubuntu's GnuCash is 5.5. This puts Debian's, a much newer one, into a folder of its own, for the scripts that ask it for
# answers. Run as root on Ubuntu with debootstrap and debian-archive-keyring:
#
#   sudo scripts/newer-gnucash.sh /opt/gnucash
#   PATH=/opt/gnucash/run-gnucash:$PATH python3 scripts/ledger-answers.py > Fixtures/answers/ledger.json
set -euo pipefail
folder=$(realpath -m "$1")
[ ! -e "$folder" ] || { echo "$folder is there already" >&2; exit 1; }
debootstrap --variant=minbase --include=ca-certificates forky "$folder" http://deb.debian.org/debian
echo "deb http://deb.debian.org/debian sid main" > "$folder/etc/apt/sources.list"
mount -t proc proc "$folder/proc"
for shared in /home /tmp; do mkdir -p "$folder$shared"; mount --bind "$shared" "$folder$shared"; done
chroot "$folder" apt-get update
chroot "$folder" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends gnucash python3-gnucash
mkdir "$folder/run-gnucash"
cat > "$folder/run-gnucash/gnucash-cli" <<END
#!/bin/sh
exec chroot "$folder" /usr/bin/env HOME=/root PATH=/usr/bin:/bin /usr/bin/gnucash-cli "\$@"
END
# Runs a script with the Python interface of the same version: run-gnucash/gnucash-python "$PWD/scripts/formula-answers.py"
cat > "$folder/run-gnucash/gnucash-python" <<END
#!/bin/sh
exec chroot "$folder" /usr/bin/env HOME=/root PATH=/usr/bin:/bin TZ=UTC LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu/gnucash /usr/bin/python3 -B "\$@"
END
chmod +x "$folder/run-gnucash/gnucash-cli" "$folder/run-gnucash/gnucash-python"
"$folder/run-gnucash/gnucash-cli" --version
