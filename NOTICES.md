# Third-party notices

## EdgeOS integration

This project builds on the persistent configuration, bind mount and systemd integration approach of [jamesog/tailscale-edgeos](https://github.com/jamesog/tailscale-edgeos). Its [MIT license](https://github.com/jamesog/tailscale-edgeos/blob/main/LICENSE) credits James O'Gorman, 2021. The full grant, attribution and disclaimer are retained in LICENSE and the standalone script. Preserve these notices when redistributing the software or substantial portions.

## External software

The installer obtains official packages directly from [Tailscale's stable repository](https://pkgs.tailscale.com/stable/). This release does not bundle the Tailscale client, daemon, package, source or signing key. The [Tailscale source repository](https://github.com/tailscale/tailscale/blob/main/LICENSE) uses BSD-3-Clause. Its license, dependency notices and applicable service terms remain separate from this project's MIT license.

EdgeOS and router utilities are supplied by Ubiquiti. No firmware, vendor upgrade scripts, router configuration backups or vendor artwork are included. Bash, Debian package tools, systemd and other host utilities are invoked on the device. The build and test tools use Python's standard library. No external fork is bundled.

Review upstream licenses and any additional notices before distributing third-party binaries or firmware in a future release. Product names identify compatibility only.
