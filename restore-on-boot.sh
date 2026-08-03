#!/bin/sh
# Fixes VS Code Remote-SSH on Synology DSM: missing getconf, missing musl loader.
# See README.md for background. Safe to run repeatedly - every check is a no-op
# if the fix is already in place, so this can also be registered as a DSM
# Task Scheduler "Boot-up" triggered task to survive a major DSM upgrade.
#
# Usage: sudo sh restore-on-boot.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ ! -x /usr/bin/getconf ]; then
  cat > /usr/bin/getconf <<'INNER'
#!/bin/sh
# Minimal getconf shim. DSM's BusyBox shell doesn't ship getconf at all,
# which breaks Remote-SSH's bitness/libc detection. Only GNU_LIBC_VERSION
# is implemented since that's the only query Remote-SSH's installer needs.
if [ "$1" = "GNU_LIBC_VERSION" ]; then
  echo "glibc 2.31"
  exit 0
fi
exit 1
INNER
  chmod 755 /usr/bin/getconf
  echo "Installed getconf shim at /usr/bin/getconf"
else
  echo "getconf already present, skipping"
fi

if [ ! -f /lib/ld-musl-x86_64.so.1 ]; then
  if [ -f "$SCRIPT_DIR/ld-musl-x86_64.so.1" ]; then
    cp "$SCRIPT_DIR/ld-musl-x86_64.so.1" /lib/ld-musl-x86_64.so.1
    chmod 755 /lib/ld-musl-x86_64.so.1
    echo "Installed musl loader at /lib/ld-musl-x86_64.so.1"
  else
    echo "ld-musl-x86_64.so.1 not found next to this script - see README.md" >&2
    exit 1
  fi
else
  echo "musl loader already present, skipping"
fi
