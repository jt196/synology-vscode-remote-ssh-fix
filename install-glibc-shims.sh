#!/bin/sh
# Make VS Code Remote-SSH detect DSM as a glibc (GNU) environment so it
# downloads and runs the glibc server build (server-linux-x64), which works
# natively on DSM. Idempotent - safe to re-run and safe as a boot-up task.
#
# Why:
#   The code CLI's prereq check (cli/src/util/prereqs.rs) picks the server
#   build from two probes:
#     1. `ldd --version`            -> must report glibc >= 2.28
#     2. /usr/lib64/libstdc++.so.6  -> must contain GLIBCXX >= 3.4.25
#   DSM ships no ldd, so probe 1 fails and the check falls through to the
#   musl branch, which is broken on DSM. Probe 2 already passes natively:
#   on DSM /usr/lib64 is a PRE-EXISTING symlink to /usr/lib, so the path
#   resolves to DSM's real libstdc++ (6.0.31, GLIBCXX_3.4.31).
#
# !! WARNING: never create or modify anything under /usr/lib64 on DSM. !!
#   It is a symlink into /usr/lib; writing through it (e.g. `ln -sf`)
#   replaces the real files in /usr/lib and can self-loop the system
#   libstdc++ link, breaking EVERY C++ binary (ssh, sudo, web UI).
#   This script only creates ONE file: the ldd shim in /usr/bin.
#
# DSM-upgrade note: /usr/bin is on the system partition and may be wiped by
# a major DSM upgrade. Register this script as a boot-up task in DSM Task
# Scheduler (user: root) to self-repair, same as restore-on-boot.sh.
set -e

LDD_SHIM=/usr/bin/ldd
LIBSTDC_PROBE=/usr/lib64/libstdc++.so.6

echo "==> installing $LDD_SHIM"
cat > "$LDD_SHIM" <<'SHIM'
#!/bin/sh
# Shim: reports the real glibc version so VS Code's prereq check selects
# the glibc server build. Real glibc on DSM 7.3.2 is 2.36.
case "$1" in
        --version)
                echo "ldd (GNU libc) 2.36"
                exit 0
                ;;
esac
exit 1
SHIM
chmod 755 "$LDD_SHIM"

echo "==> verifying ldd shim"
"$LDD_SHIM" --version

echo "==> verifying libstdc++ probe ($LIBSTDC_PROBE)"
if [ ! -e "$LIBSTDC_PROBE" ]; then
        echo "ERROR: $LIBSTDC_PROBE does not resolve (unexpected DSM layout)" >&2
        exit 1
fi
# Refuse to proceed if the resolution chain looks like a leftover broken
# install (self-referential or unexpected link target).
TARGET=$(readlink "$LIBSTDC_PROBE")
case "$TARGET" in
        *libstdc++.so.6.0.*)
                ;;
        *)
                echo "ERROR: $LIBSTDC_PROBE has unexpected link target: $TARGET" >&2
                echo "Refusing to continue - investigate before touching anything." >&2
                exit 1
                ;;
esac
grep -aoE "GLIBCXX_[0-9.]+" "$LIBSTDC_PROBE" | sort -V | tail -n 1

echo "install-glibc-shims: done"