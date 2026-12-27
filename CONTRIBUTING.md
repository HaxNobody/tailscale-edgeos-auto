# Testing and release process

Run in a disposable Linux workspace as an unprivileged user. The tests rewrite script paths into a temporary tree, stand in for the bind mount with a symlink, and mock systemd, signing, APT and package installation. They do not test actual hardware, repository connectivity or authentication.

```sh
bash -n edgeos-tailscale.sh
python3 tests/smoke.py
python3 tools/build.py
sha256sum -c SHA256SUMS
```

The tests cover 14 scenarios per firmware family. Exit code 1 in an individual negative scenario is expected. The test runner itself must return zero. Use Python 3.9 or newer with Bash, coreutils, jq and flock available.

For hardware validation provide model, firmware, package architecture, free flash and RAM, installation type, prior and resulting package versions, and whether the identity survived. Include results for ordinary reboot and firmware recovery separately. Remove credentials, personal addresses, IPs, tailnet names, hostnames and auth links. Never upload state files or configuration archives.

## Publishing v1.0.0

1. Review the license and contributor attribution. Confirm the hardware table against real tests. Use the files in this directory as the repository root.
2. Run the checks above. The builder updates the GitHub install command in README.md and regenerates SHA256SUMS. Run it after any script change. Pass the final owner/repository when publishing under a different name.
3. Commit the exact tested contents and tag the commit v1.0.0. Use RELEASE.md for the release description. Publish edgeos-tailscale.sh and SHA256SUMS as matching assets.
4. For a short one-line installation command, run `python3 tools/build.py OWNER/REPOSITORY` with the actual public GitHub repository. The command uses the tagged source and pins its SHA-256. Verify the public URL and checksum before sharing it. Do not change the tagged script in place.

The release archive intentionally contains no Git history, private configuration, build credentials or live router logs.
