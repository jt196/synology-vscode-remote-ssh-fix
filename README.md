# synology-vscode-remote-ssh-fix

Fix for VS Code's **Remote - SSH** extension failing to install/start its server on a **Synology NAS (DSM)**.

## Symptoms

You're trying to connect VS Code to a Synology NAS over Remote-SSH, and hit one or more of:

```
main: line 129: getconf: command not found
```

```
[server] error: This machine does not meet Visual Studio Code Server's prerequisites, expected either...
  - find /lib/ld-musl-x86_64.so.1, which is required to run the Visual Studio Code Server in musl environments
```

```
[server] Error relocating /lib/libstdc++.so.6: __strftime_l: symbol not found
[server] Error relocating /lib/libstdc++.so.6: __cxa_thread_atexit_impl: symbol not found
```

...and the connection either fails outright or gets stuck endlessly re-downloading the server and never finishes installing.

If you're instead seeing an **infinite reconnect loop** with `listen EINVAL` on an askpass socket path (macOS client-side, not a NAS issue) — that's a separate, already-fixed bug. See [Step 0](#step-0-update-the-extension-first) below.

## Why this happens

1. **`getconf` is missing.** DSM's shell is BusyBox-based and doesn't ship `getconf` at all. Remote-SSH's install script calls `getconf LONG_BIT` for bitness detection, and the missing command breaks that check.
2. **Remote-SSH always picks the Alpine (musl) server build on Linux.** Looking at the actual installer script bundled with the extension (`linux-exec-server-installer.sh`), for any non-`armhf` Linux host it unconditionally selects the Alpine/musl build — this isn't a detection bug, it's just how the script is written. DSM is a normal glibc system, so the musl-linked binary can't run: it's missing `/lib/ld-musl-x86_64.so.1`.
3. **Even with the musl loader present, the Alpine build's `libstdc++` requirements don't line up with DSM's**, causing a `relocating ... symbol not found` crash on startup for some DSM versions.

None of this is Synology-specific malice or a broken NAS — it's Remote-SSH's Linux server bootstrap making assumptions that don't hold on DSM.

## Step 0: update the extension first

If you're also seeing the connection succeed briefly and then cycle/reconnect every ~5 seconds forever (`listen EINVAL` on a `vscode-ssh-askpass-*.sock` path, macOS only) — that was a real regression in Remote-SSH `0.123.0`, fixed upstream in `0.124.0`. Update the "Remote - SSH" extension in VS Code first ([tracking issue](https://github.com/microsoft/vscode-remote-release/issues/11672)). It's unrelated to the getconf/musl issues below but commonly hit right alongside them.

## Fix - Option 1: glibc shim

1. Copy this repo onto your NAS (e.g. `git clone` if git is available, or just copy the scripts into the same directory over SSH/SFTP/Synology's own File Station).
2. SSH in and run it once with root:
   ```sh
   sudo sh install-glibc-shims.sh
   ```
3. Retry the VS Code connection.

This script makes VS Code **detect DSM as a glibc environment** so it downloads and runs the native glibc server build (`server-linux-x64`), which works natively without musl patches. It does this by installing a tiny `ldd` shim in `/usr/bin` that reports the real glibc version.

### Fix - Option 2: `restore-on-boot.sh` (musl loader fallback)

This script copies `ld-musl-x86_64.so.1` to `/lib` and patches `getconf` in `/usr/bin`. It works by providing the musl loader that Remote-SSH's Alpine build requires, but it may still hit `libstdc++` symbol mismatches on some DSM versions.

### Make it survive a DSM upgrade (recommended)

`/usr/bin` and `/lib` normally survive a reboot fine — the only real risk is a **major** DSM version upgrade re-imaging the system partition and wiping both files. Register the script as a boot-time safety net so it silently repairs itself if that ever happens:

**DSM Control Panel → Task Scheduler → Create → Triggered Task → User-defined script**
- User: `root` (needed to write to `/usr/bin` and `/lib`)
- Event: **Boot-up**
- Run command: full path to whichever script you used, e.g. `/volume1/homes/<you>/synology-vscode-remote-ssh-fix/restore-on-boot.sh` or `/volume1/homes/<you>/synology-vscode-remote-ssh-fix/install-glibc-shims.sh`

Both scripts are idempotent — they only write anything if a file is actually missing, so it's safe to run on every boot. You can safely run **both** scripts — they touch different files (`install-glibc-shims.sh` writes `/usr/bin/ldd`, `restore-on-boot.sh` writes `/lib/ld-musl-x86_64.so.1` and `/usr/bin/getconf`) and don't conflict with each other.

### If you still hit the `libstdc++` relocation crash (musl loader method)

The musl loader alone doesn't fix everything on every DSM version. If you used `restore-on-boot.sh` and still see:
```
Error relocating /lib/libstdc++.so.6: __strftime_l: symbol not found
```
the fallback is to manually stage the **glibc** (non-Alpine) server build in place of what Remote-SSH downloaded, for whatever commit your VS Code version is on:

```sh
# Find <COMMIT> from the Remote-SSH output log ("Using commit id ... for server")
ssh your-nas 'wget -q -O /tmp/server.tar.gz "https://update.code.visualstudio.com/commit:<COMMIT>/server-linux-x64/stable"'
ssh your-nas 'tar xzf /tmp/server.tar.gz -C /tmp/server-build'
# Move the extracted top-level folder into place:
ssh your-nas 'mv /tmp/server-build/vscode-server-linux-x64 ~/.vscode-server/cli/servers/Stable-<COMMIT>/server'
```

This is tied to the exact commit id, so it needs redoing on every VS Code update — it's a last resort, not something this repo automates.

## What's *not* covered here

`scp`/SFTP subsystem requests failing (`subsystem request failed on channel 0`) despite `Subsystem sftp internal-sftp` being correctly present in `sshd_config` — hit this on one DSM install, root cause never fully diagnosed. If Remote-SSH's local-download-then-`scp` fallback path is failing for you, that's a separate, unrelated issue.

## Contributing

If you hit this on a DSM version where the fix needs tweaking (different libc requirements, different `getconf` query needed), PRs welcome.

## License

MIT. `ld-musl-x86_64.so.1` is redistributed under musl libc's own MIT license, extracted unmodified from the official `alpine` Docker image.
