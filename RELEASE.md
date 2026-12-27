# Tailscale for EdgeOS v1.0.0

First public release for Ubiquiti EdgeOS 3.0.1.

- Install official stable Tailscale packages or migrate a recognized setup while retaining the existing node identity and preferences.
- Stage package downloads in RAM. Check flash, memory, signing key, package digest and Debian architecture.
- Choose daily updates (03:00 by default), a weekly check, or manual updates during installation.
- Recover remote access on compatible firmware layouts using a verified copy of the previous daemon in RAM. Keep control over when to delete rollback firmware.

Start with the README and keep local management available. Hardware validation covers the ER-X workflow. Other e50 devices and the e100, e200, e300 and e1000 families are experimental. Consult the compatibility table before installing. Firmware recovery depends on the existing layout and available resources. Automatic downgrade is not included.
