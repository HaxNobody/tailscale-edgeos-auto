# Tailscale for EdgeOS

**One-command installation and automatic updates for Ubiquiti EdgeRouters.**

Install official Tailscale packages from the stable channel. The installer keeps node identity under `/config`, stages downloads in RAM and checks available space before installation. New installations check for updates daily at 03:00 router time. Choose a different schedule or turn updates off at installation.

**First release · v1.0.0** — Unofficial community project. Start with local management available. Installing a package or switching daemons can interrupt Tailscale SSH.

## Install or migrate

Back up your router configuration and Tailscale state privately. Verify the router clock, DNS and independent Internet access. Review [the installer](edgeos-tailscale.sh), then paste this command into an interactive SSH shell with sudo access. It downloads the tagged script from GitHub, verifies its SHA-256 before execution and removes the temporary file afterward.

<!-- install -->
```sh
sudo /bin/bash -c 'set -e; umask 077; f=$(mktemp /tmp/edgeos-ts.XXXXXX); trap "rm -f -- $f" EXIT; curl -fsSL --proto "=https" --proto-redir "=https" "https://raw.githubusercontent.com/HaxNobody/tailscale-edgeos-auto/v1.0.0/edgeos-tailscale.sh" -o "$f"; echo "9fd10eddee32a485072f5e67ee88db90b0bd2efda667d10ae5e0e9341cb9bd92  $f" | sha256sum -c -; /bin/bash "$f" install'
```
<!-- /install -->

Press **Enter** to accept the displayed schedule, or enter one of these choices.

| Input | When the router checks for stable updates |
| --- | --- |
| `daily 03:00` | Every day at 3 AM, the default for new nodes and jamesog migrations |
| `daily 22:15` | Every evening at 10:15 PM |
| `weekly Sun 02:30` | Sundays at 2:30 AM |
| `off` | Manual updates only. Firmware recovery remains active. |

Use 24-hour local time and Mon, Tue, Wed, Thu, Fri, Sat or Sun. Existing managed installations keep their saved policy by default. An older enabled flag maps to daily 03:00 and a disabled managed installation stays off. Without a terminal the installer uses the displayed default automatically. A fresh node prints an authorization URL. Confirm your existing IP and preferences after migration.

For local installation, copy `edgeos-tailscale.sh` to `/tmp` by SCP and run the following commands. The first checks the model family and package architecture without modifying the router.

```sh
sudo bash /tmp/edgeos-tailscale.sh platform
sudo bash /tmp/edgeos-tailscale.sh install
```

Use `migrate` instead of `install` to refuse fresh enrollment. The installer accepts [jamesog’s layout](https://github.com/jamesog/tailscale-edgeos) and recognized managed installations. It checks that the active and persistent state files are the same file. It backs up recognized hooks under `/config/tailscale/migration-backup`, retires the original firstboot script, and replaces the post-config launcher. It preserves the running package, node settings, additional drop-ins and saved scheduling preference. Migrate only while the permanent daemon is running. Investigate any unknown hooks or state conflicts before retrying.

Fresh installs default to `--accept-dns=false --accept-routes=false`. They do not enable Tailscale SSH or advertise subnets. If login is interrupted, resume with `sudo tailscale up --accept-dns=false --accept-routes=false` on the **new** node. Rerun install after login if needed.

## Hardware and firmware

Initial installation targets **EdgeOS 3.0.1**. [Ubiquiti’s platform list](https://help.uisp.com/hc/en-us/articles/22591244620311-EdgeRouter-Manual-TFTP-Recovery) identifies these five firmware families. The script reads the firmware identifier and uses `dpkg --print-architecture`. The architecture column is the Debian package type accepted by this release, not the CPU word size.

| Family | Model | Debian | Validation |
| --- | --- | --- | --- |
| e50 | ER-X | mipsel | Hardware-tested workflow |
| e50 | ER-X-SFP, ER-10X, EdgePoint EP-R6 | mipsel | Experimental |
| e100 | ERLite-3, ERPoE-5 | mips | Experimental |
| e200 | ER-8, ERPro-8, EdgePoint EP-R8 | mips | Experimental |
| e300 | ER-4, ER-6P, ER-12, ER-12P | mips | Experimental |
| e1000 | ER-8-XG (Infinity) | mips | Experimental |

On ER-X, testing covered migration, a Tailscale package upgrade, reboot, RAM rescue after reinstalling the same firmware, and permanent package restoration. The release packaging and expanded platform detection were tested in simulation. Fresh enrollment, an unattended upgrade to a future release, and recovery across different firmware versions still need hardware validation.

Experimental means the installer recognizes the family and architecture. Live package availability, performance, boot hooks and rollback paths have not been verified on these models. A compatible Tailscale stable package for Debian Stretch must be available for the native architecture. No cross-architecture fallback is attempted. Other firmware, including EdgeOS 2.x, and other Ubiquiti operating systems are outside the installation target.

The script expects Bash, systemd, APT HTTPS, GnuPG, curl, jq, flock, dpkg, tmpfs on /tmp and normal EdgeOS utilities. The installer checks the repository signing key against fingerprint `2596A99EAAB33821893C0A79458CA832957F5868`. A key rotation may require an installer update. Keep TLS and APT verification enabled.

## Verify and manage automatic upgrades

The installed path and systemd names are retained for compatibility.

```sh
sudo /config/tailscale/erx-tailscale.sh status
sudo tailscale ip -4
sudo /config/tailscale/erx-tailscale.sh check
sudo systemctl list-timers --all | grep erx
sudo grep erx-tailscale /var/log/messages | tail -20
```

After a legacy migration, back up any firstboot Tailscale package before running `sudo /config/tailscale/erx-tailscale.sh reclaim`. This deletes matching native Tailscale recovery archives from the firstboot directory. Keeping one can consume space and reinstall an outdated version. Existing EdgeOS APT repository entries are left untouched.

Change the schedule at any time. Run the first command for a prompt, or choose one of the direct commands below it. Each change takes effect immediately without restarting Tailscale.

```sh
sudo /config/tailscale/erx-tailscale.sh schedule
sudo /config/tailscale/erx-tailscale.sh schedule weekly Sat 02:45
sudo /config/tailscale/erx-tailscale.sh schedule daily 03:00
sudo /config/tailscale/erx-tailscale.sh disable
```

For scripted installation append the desired policy, for example `sudo bash /tmp/edgeos-tailscale.sh install weekly Fri 01:30`. The installed manager stores the choice in `/config/tailscale/update-schedule`.

| Command | Behavior |
| --- | --- |
| `status` | Display version, architecture, services, free RAM and flash |
| `check` | Query stable channel and preflight a newer package if available |
| `update` | Queue an immediate update in a separate systemd service |
| `enable` / `disable` | Enable the default daily schedule when off, or disable routine updates |
| `probe` | Verify a RAM copy and run its version command |
| `rehearse` | Simulate RAM use, authenticate a download and sample memory during decompression |

The systemd calendar timer `erx-ts-update.timer` uses the router’s local clock. A missed check waits for the next scheduled time. A separate recovery timer, `erx-ts.timer`, starts about 90 seconds after activation and checks every 15 minutes regardless of the update schedule. The updater does not update itself, flash firmware, delete firmware images or automatically downgrade a failed package.

## Firmware recovery

Use independent LAN access, a current backup and stable power. Allow room for the firmware archive in RAM and the new image and configuration on flash. The updater defers work when EdgeOS reports a firmware operation in progress. Avoid overlapping maintenance tasks.

After boot, if the package is absent, the maintenance service checks for the previous daemon at `/root.dev/w.o/usr/sbin/tailscaled`. When available and within budget, it copies that executable to RAM, matches its SHA-256 against the saved digest, and starts it with the persistent identity. The CLI can be absent. Where the previous executable is unavailable, the updater can attempt a direct authenticated installation if resources permit. A working WAN is required for downloading the package.

On ER-X the test left 26.5 MiB free with both firmware images retained. The RAM service restored remote access while the permanent installation waited. On a larger device installation can proceed without deleting the rollback image if the budget is met. Normal installation requires the package’s full Installed-Size plus 12 MiB free on flash and approximately the download size plus 64 MiB available RAM. With active rescue, the RAM reserve drops to 52 MiB.

1. Confirm the new firmware boots, verify network operation and inspect `sudo systemctl status erx-ts-rescue.service`. Allow several minutes. Use local access if recovery fails.
2. If space is tight, run `check` and confirm the authenticated download succeeds before considering removal of the rollback image. A final flash-budget refusal is expected on a full device.
3. Retire the previous firmware only after validating the new one and confirming local access. Deletion is irreversible. A power loss also loses the RAM daemon. Avoid rebooting until permanent recovery finishes.
4. Wait for the timer or run `sudo systemctl --no-block start erx-ts.service`. Reconnect after the daemon transition. Verify the same node IP, active `tailscaled`, inactive rescue and a successful maintenance result.

## Contributing

See [release and testing notes](CONTRIBUTING.md). Report hardware results without credentials, state files or identifying logs.

## License and credits

MIT. See [LICENSE](LICENSE) and [third-party notices](NOTICES.md). Thanks to James O’Gorman for the EdgeOS integration approach. This is an independent project and is not endorsed by Ubiquiti or Tailscale.
