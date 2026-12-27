#!/bin/bash
# Tailscale for EdgeOS v1.0.0 | SPDX-License-Identifier: MIT
# Acknowledgment: https://github.com/jamesog/tailscale-edgeos
# MIT License
#
# Copyright (c) 2026 Tailscale for EdgeOS contributors
# Copyright (c) 2021 James O'Gorman
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C DEBIAN_FRONTEND=noninteractive
base=/config/tailscale
self=$base/erx-tailscale.sh
post=/config/scripts/post-config.d/tailscale.sh
units=/etc/systemd/system
mode=${1:-check}
log() { echo "$*"; logger -t erx-tailscale -- "$*" || :; }
die() { log "$*"; exit 1; }
[[ $EUID == 0 ]] || die "Requires root"
arch=$(dpkg --print-architecture)
firmware=$(cat /etc/version)
[[ $firmware =~ ^(EdgeRouter|EdgePoint)\.ER-(e50|e100|e200|e300|e1000)\.v[0-9]+\. ]] ||
  die "Unrecognized EdgeOS firmware: $firmware"
family=${BASH_REMATCH[2]}
case "$family:$arch" in
  e50:mipsel|e100:mips|e200:mips|e300:mips|e1000:mips) ;;
  *) die "Unverified firmware and Debian architecture combination: $family / $arch" ;;
esac
case "$mode" in
  setup|install|migrate|platform)
    [[ $firmware == *.v3.0.1.* ]] || die "Installation targets EdgeOS 3.0.1"
    ;;
esac
if [[ $mode == platform ]]; then
  echo "Tailscale for EdgeOS v1.0.0 | $firmware | native package: $arch"
  echo "Platform match only. Package availability and memory are checked separately."
  exit 0
fi
status() { dpkg-query -W -f='${Status}' tailscale 2>/dev/null || :; }
version() { dpkg-query -W -f='${Version}' tailscale 2>/dev/null || :; }
ready() {
  [[ /var/lib/tailscale/tailscaled.state -ef $base/state/tailscaled.state ]] || die "Wrong or missing state mount"
}
# Pin the working daemon before moving to a new firmware image.
pin_daemon() {
  local digest
  digest=$(sha256sum /usr/sbin/tailscaled)
  printf '%s\n' "${digest%% *}" > "$base/daemon.sha256.new"
  mv -f "$base/daemon.sha256.new" "$base/daemon.sha256"
}
mem() { awk '/^MemAvailable:/{print $2}' /proc/meminfo; }
avail() { df -Pk "$1" | awk 'END{print $4}'; }
busy_fw() {
  [[ -e /var/run/downloading || -e /var/run/upgrading || -e /var/run/needsareboot ]]
}
# Only the daemon is needed for SSH. Never modify the previous image.
rescue() {
  local source=/root.dev/w.o/usr/sbin/tailscaled dest=/run/erx-rescue/tailscaled sum kb
  if [[ $mode == probe ]]; then source=/usr/sbin/tailscaled; dest=/run/erx-rescue/tailscaled-probe; fi
  if [[ $mode != probe ]] && systemctl is-active --quiet erx-ts-rescue.service; then return 0; fi
  [[ -s $base/daemon.sha256 ]] || return 1
  read -r sum < "$base/daemon.sha256"
  [[ $sum =~ ^[0-9a-f]{64}$ ]] || return 1
  if [[ ! -x $dest ]]; then
    [[ -f $source && ! -L $source ]] || return 1
    awk '$2=="/run" && $3=="tmpfs"{ok=1} END{exit !ok}' /proc/mounts || return 1
    kb=$(( $(stat -c %s "$source") / 1024 + 1 ))
    (( $(mem) > kb+65536 && $(avail /run) > kb+8192 )) || return 1
    install -d -m 700 /run/erx-rescue || return 1
    install -m 700 "$source" "$dest" || { rm -f "$dest"; return 1; }
  fi
  echo "$sum  $dest" | sha256sum -c - || { rm -f "$dest"; return 1; }
  if [[ $mode == probe ]]; then
    "$dest" --version || { rm -f "$dest"; return 1; }
    rm -f "$dest"
    log "RAM copy and version test passed"
    return 0
  fi
  systemctl start erx-ts-rescue.service || return 1
  log "RAM rescue daemon started. Verify access before any further firmware work."
}
first=/config/scripts/firstboot.d/tailscale.sh
statefile=$base/state/tailscaled.state
live=/var/lib/tailscale
overrides=$base/systemd/tailscaled.service.d
backup=$base/migration-backup
lock() {
  exec 9>/run/erx-ts.lock
  flock -n 9 || die "Maintenance already running"
  busy_fw && die "Firmware maintenance pending"
  return 0
}
# Write in the destination directory and rename, never truncate a live hook.
put() {
  local path=$1 perm=$2 temp
  [[ ! -L $path ]] || die "Unexpected link at $path"
  temp=$(mktemp "$path.XXXXXX")
  cat > "$temp"
  chmod "$perm" "$temp"
  mv -f "$temp" "$path"
}
key() (
  set -e
  d=$(mktemp -d /tmp/erx-key.XXXXXX)
  trap 'rm -rf -- "$d"' EXIT
  export GNUPGHOME=$d
  if [[ -s $base/stretch.gpg ]]; then
    cp "$base/stretch.gpg" "$d/input.gpg"
  else
    curl -fsSL --proto '=https' --proto-redir '=https' --max-time 60 https://pkgs.tailscale.com/stable/debian/stretch.asc |
      gpg --batch --dearmor > "$d/input.gpg"
  fi
  local pin=2596A99EAAB33821893C0A79458CA832957F5868
  # Export only the expected primary key, even if the response contains more keys.
  gpg --batch --import "$d/input.gpg"
  gpg --batch --export "$pin" > "$d/verified"
  [[ -s $d/verified ]] || die "Unexpected signing key"
  put "$base/stretch.gpg" 644 < "$d/verified"
)
mount_check() {
  [[ $live -ef $base/state ]] || die "Refusing to use a different state directory"
}
# Router-local time. Treat the saved setting as data, never shell input.
setting=$base/update-schedule
parse_schedule() {
  [[ $1 != *$'\t'* ]] || return 1
  local clock='([01][0-9]|2[0-3]):[0-5][0-9]'
  if [[ $1 == off ]]; then
    calendar=
  elif [[ $1 =~ ^daily[[:blank:]]$clock$ ]]; then
    calendar="*-*-* ${1#* }:00"
  elif [[ $1 =~ ^weekly[[:blank:]](Mon|Tue|Wed|Thu|Fri|Sat|Sun)[[:blank:]]$clock$ ]]; then
    calendar="${BASH_REMATCH[1]} *-*-* ${1##* }:00"
  else
    return 1
  fi
  schedule=$1
}
load_schedule() {
  local saved='daily 03:00'
  if [[ -f $setting ]]; then
    saved=$(cat "$setting")
  elif [[ ${1:-} == managed && ! -e $base/auto && ! -e $base/new-install ]]; then
    saved=off
  fi
  parse_schedule "$saved" || { log "Invalid saved update policy, disabling routine upgrades"; parse_schedule off; }
}
choose_schedule() {
  local answer="${1:-}"
  if [[ -z $answer && -t 0 ]]; then
    printf 'Automatic Tailscale updates (router time %s)\n' "$(date '+%a %H:%M %Z')"
    echo 'Enter daily HH:MM, weekly Sun HH:MM (Mon through Sun), or off.'
    echo "PRESS ENTER TO ACCEPT THE DEFAULT SHOWN IN BRACKETS."
    while true; do
      read -r -p "Update schedule [$schedule]: " answer || die "Input cancelled"
      [[ -n $answer ]] || return 0
      parse_schedule "$answer" && return 0
      echo 'Example: weekly Sat 02:30'
    done
  elif [[ -n $answer ]]; then
    parse_schedule "$answer" || die "Use daily HH:MM, weekly Sun HH:MM, or off"
  fi
  return 0
}
save_schedule() {
  printf '%s\n' "$schedule" | put "$setting" 600
  log "Automatic Tailscale updates: $schedule (router local time)"
}
write_calendar() {
  put "$units/erx-ts-update.service" 644 <<UNIT
[Unit]
Description=Check for a stable Tailscale upgrade
After=vyatta-router.service erx-ts.service
RequiresMountsFor=/var/lib/tailscale
[Service]
Type=oneshot
ExecStart=$self calendar
TimeoutStartSec=0
UNIT
  if [[ -n $calendar ]]; then
    put "$units/erx-ts-update.timer" 644 <<UNIT
[Unit]
Description=Check Tailscale updates ($schedule)
[Timer]
OnCalendar=$calendar
AccuracySec=1s
Persistent=false
UNIT
  else
    systemctl stop erx-ts-update.timer 2>/dev/null || :
    rm -f "$units/erx-ts-update.timer"
  fi
}
activate_calendar() {
  if [[ -n $calendar ]]; then systemctl --no-block restart erx-ts-update.timer; fi
}

make_units() {
  mkdir -p "$overrides" "$units" /usr/share/keyrings "$live"
  put "$base/systemd/var-lib-tailscale.mount" 644 <<UNIT
[Mount]
What=$base/state
Where=$live
Type=none
Options=bind
UNIT
  put "$overrides/mount.conf" 644 <<UNIT
[Unit]
RequiresMountsFor=$live
UNIT
  put "$overrides/wait-for-networking.conf" 644 <<UNIT
[Unit]
After=vyatta-router.service
Wants=vyatta-router.service
UNIT
  # Restore a saved defaults file only on a clean firmware image.
  if [[ -s $base/daemon.defaults && ! -e /etc/default/tailscaled ]]; then
    mkdir -p /etc/default
    put /etc/default/tailscaled 600 < "$base/daemon.defaults"
  fi
  install -m 644 "$base/stretch.gpg" /usr/share/keyrings/tailscale-stretch-stable.gpg
  install -m 644 "$base/systemd/var-lib-tailscale.mount" "$units/"
  drop=$units/tailscaled.service.d
  if [[ ! -e $drop ]]; then ln -s "$base/systemd/tailscaled.service.d" "$drop"; fi
  [[ $drop -ef $base/systemd/tailscaled.service.d ]] || die "Unexpected unit overrides"
  cat > "$units/erx-ts.service" <<UNIT
[Unit]
Description=EdgeRouter Tailscale maintenance
After=vyatta-router.service network.target
RequiresMountsFor=/var/lib/tailscale
[Service]
Type=oneshot
ExecStart=$self scheduled
TimeoutStartSec=0
UNIT
  cat > "$units/erx-ts-rescue.service" <<UNIT
[Unit]
Description=EdgeOS temporary Tailscale daemon in RAM
After=vyatta-router.service network.target
Conflicts=tailscaled.service
Before=tailscaled.service
RequiresMountsFor=/var/lib/tailscale
ConditionPathExists=/run/erx-rescue/tailscaled
[Service]
Type=notify
RuntimeDirectory=tailscale
RuntimeDirectoryMode=0755
Environment=PORT=41641
EnvironmentFile=-$base/daemon.defaults
ExecStart=/run/erx-rescue/tailscaled --state=/var/lib/tailscale/tailscaled.state --socket=/run/tailscale/tailscaled.sock --port=\${PORT} \$FLAGS
ExecStopPost=/run/erx-rescue/tailscaled --cleanup
Restart=on-failure
RestartSec=15
UNIT
  cat > "$units/erx-ts.timer" <<UNIT
[Unit]
Description=Check Tailscale recovery
[Timer]
OnActiveSec=90s
OnUnitActiveSec=15min
UNIT
  write_calendar
  systemctl daemon-reload
}
setup_manager() {
  lock
  local f kind=fresh
  for f in install gpg curl apt-get apt-cache jq systemctl dpkg-deb sha256sum; do
    command -v "$f" >/dev/null || die "Missing $f"
  done
  [[ -f /usr/lib/apt/methods/https ]] || die "Missing APT HTTPS transport"
  [[ -f $0 && ! -L $base && ! -L $base/state && ! -L $overrides && ! -L $live ]] || die "Run a local script file, check for unexpected symlinks"
  [[ ! -e $units/tailscaled.service.d || $units/tailscaled.service.d -ef $overrides ]] || die "Unmanaged systemd overrides"
  [[ ! -L $post && ! -L $first && ! -L $base/systemd && ! -L $backup && ! -L $self ]] || die "Unexpected management symlink"
  if [[ -e $post ]]; then
    if grep -Fq "exec $self boot" "$post"; then kind=managed
    elif grep -q 'install-packages' "$post" && grep -q 'var-lib-tailscale.mount' "$post"; then kind=jamesog
    else die "Unknown post-config script, refusing replacement"; fi
  fi
  if [[ -e $first ]]; then
    grep -q 'var-lib-tailscale.mount' "$first" && grep -q 'post-config.d/tailscale.sh' "$first" || die "Unknown firstboot hook"
  fi
  if [[ $(status) == 'install ok installed' ]]; then
    [[ $kind != fresh && -s $statefile ]] || die "Unmanaged installation or missing identity"
    ready
    systemctl is-active --quiet tailscaled || die "Migration needs an active installed daemon"
  else
    [[ ${1:-} != migrate ]] || die "No installed daemon to migrate"
    [[ $kind == fresh || ( $kind == managed && -e $base/new-install ) ]] || die "Restore existing installation first"
    [[ ! -e $statefile && ! -e $live/tailscaled.state && ! -e /usr/sbin/tailscaled && ! -e $base/daemon.sha256 ]] || die "Existing Tailscale data, refusing fresh enrollment"
    [[ ! -e $first ]] || die "Incomplete legacy installation"
    if [[ -d $live && ! $live -ef $base/state ]]; then
      [[ -z $(ls -A "$live") ]] || die "Nonempty unmanaged state directory"
      if awk '$2=="/var/lib/tailscale"{found=1} END{exit !found}' /proc/mounts; then die "Existing mount"; fi
    fi
    kind=fresh
  fi
  load_schedule "$kind"
  choose_schedule "${2:-}"
  mkdir -p "$base" /config/scripts/post-config.d
  install -d -m 700 "$backup"
  for f in "$post" "$first" "$self" "$base/stretch.gpg" "$overrides/mount.conf" "$overrides/wait-for-networking.conf" "$base/systemd/var-lib-tailscale.mount"; do
    local name=${f##*/} parent=${f%/*}
    name=${parent##*/}-$name
    if [[ -f $f && ! -e $backup/$name ]]; then install -m 600 "$f" "$backup/$name"; fi
  done
  if [[ $kind == fresh ]]; then
    (( $(avail /) >= 72288 )) || die "Insufficient space for new installation"
  fi
  key
  if [[ $kind == fresh ]]; then
    install -d -m 700 "$base/state"
    touch "$base/new-install"
  else
    if [[ -s /etc/default/tailscaled && ! -e $base/daemon.defaults ]]; then
      put "$base/daemon.defaults" 600 < /etc/default/tailscaled
    fi
    pin_daemon
  fi
  make_units
  systemctl start var-lib-tailscale.mount
  mount_check
  save_schedule
  put "$self" 700 < "$0"
  printf '#!/bin/sh\nexec %s boot\n' "$self" | put "$post" 755
  if [[ -f $first ]]; then mv -f "$first" "$backup/retired-firstboot.sh"; fi
  if [[ $kind == fresh ]]; then
    log "Installing official package on new node"
    exec 9>&-
    exec "$self" bootstrap
  fi
  rm -f "$base/new-install"
  systemctl start erx-ts.timer
  activate_calendar
  log "v1.0.0 $kind migration complete. State preserved, daemon left running."
  if compgen -G "/config/data/firstboot/install-packages/tailscale_*_${arch}.deb" >/dev/null; then
    log "Legacy recovery archive remains. Back it up, then run $self reclaim"
  fi
}
case $mode in
 setup|install|migrate) setup_manager "$mode" "${*:2}"; exit 0 ;;
 reclaim)
  lock
  ready
  systemctl is-active --quiet tailscaled || die "Daemon inactive"
  [[ -s $base/daemon.sha256 && ! -e $first ]] || die "Complete migration first"
  for f in /config/data/firstboot/install-packages/tailscale_*_${arch}.deb; do
    [[ -f $f && ! -L $f ]] || continue
    [[ $(dpkg-deb -f "$f" Package) == tailscale && $(dpkg-deb -f "$f" Architecture) == "$arch" ]] || die "Unexpected package"
    rm -- "$f"
    log "Removed legacy archive $f"
  done
  exit 0 ;;
 status)
  echo "Tailscale for EdgeOS v1.0.0 ($family/$arch) | package: $(version) | $(status)"
  load_schedule managed
  echo "Automatic updates: $schedule (router local time)"
  if [[ -n $calendar ]]; then systemctl list-timers --all | grep erx-ts-update || :; fi
  for unit in tailscaled erx-ts-rescue erx-ts.timer var-lib-tailscale.mount; do
    echo "$unit: $(systemctl is-active "$unit" || :)"
  done
  echo "Flash $(avail /) KiB free, RAM $(mem) KiB available"
  exit 0 ;;
 boot)
  [[ -s $base/stretch.gpg && ( -s $statefile || ( -f $base/new-install && -x /usr/sbin/tailscaled ) ) ]] || die "Missing persistent key or node state"
  load_schedule managed
  make_units
  systemctl --no-block start erx-ts.timer
  activate_calendar
  if [[ $(status) == 'install ok installed' ]]; then systemctl --no-block start tailscaled; fi
  exit 0 ;;
 schedule|enable|disable)
  lock
  [[ -x $self ]] || die "Install first"
  load_schedule managed
  case $mode in
    disable) parse_schedule off ;;
    enable) if [[ $schedule == off ]]; then parse_schedule "daily 03:00"; fi ;;
    schedule) choose_schedule "${*:2}" ;;
  esac
  save_schedule
  write_calendar
  systemctl daemon-reload
  activate_calendar
  exit 0 ;;
 update)
  [[ -x $self ]] || die "Run setup first"
  exec systemd-run --no-block --unit=erx-ts-manual "$self" apply ;;
 check|rehearse|probe|apply|scheduled|calendar|bootstrap) ;;
 *) die "Modes: install migrate status reclaim check rehearse probe setup update schedule enable disable" ;;
esac
exec 9>/run/erx-ts.lock
flock -n 9 || die "Maintenance already running"
busy_fw && die "Firmware maintenance pending"
if [[ $mode == bootstrap ]]; then
  [[ -f $base/new-install && ! -e $statefile && ! -e /usr/sbin/tailscaled ]] || die "Refusing to enroll an existing node"
  mount_check
else
  ready
fi
if [[ $mode == probe ]]; then
  [[ -s $base/daemon.sha256 && -x /usr/sbin/tailscaled ]] || die "Run setup on a working installation first"
  rescue || die "RAM probe failed"
  exit 0
fi
state=$(status)
old=$(version)
trial=0
if [[ $mode == rehearse ]]; then
  [[ $state == 'install ok installed' ]] || die "Rehearsal requires a configured package"
  systemctl is-active --quiet tailscaled || die "Normal service must be running"
  [[ ! -e /run/erx-rescue/tailscaled ]] || die "Existing rescue copy, refusing second allocation"
  trial=1
  mode=check
fi
if [[ $mode == calendar ]]; then
  load_schedule managed
  [[ -n $calendar && $state == "install ok installed" && ! -e $base/new-install ]] || exit 0
fi
if [[ $mode == scheduled && $state == "install ok installed" ]]; then
  if [[ -e /run/erx-ts-recover ]]; then
    systemctl start tailscaled
    rm -f /run/erx-ts-recover
  fi
  exit 0
fi
if [[ $mode != check && ( -z $state || $state == 'deinstall ok config-files' || $state == 'unknown ok not-installed' ) ]]; then
  if [[ -f /root.dev/w.o/usr/sbin/tailscaled && ! -x /usr/sbin/tailscaled ]] && ! systemctl is-active --quiet tailscaled; then
    rescue || log "Could not start RAM rescue, trying package recovery"
  fi
  if (( $(avail /) < 72288 )); then
    log "Flash below minimum package budget. Retry in 15 minutes."
    if [[ $mode == scheduled ]] && systemctl is-active --quiet erx-ts-rescue.service; then exit 0; fi
    exit 1
  fi
fi
case $state in
 'install ok installed'|'deinstall ok config-files'|''|'unknown ok not-installed') ;;
 'install ok half-configured'|'install ok unpacked')
  [[ $mode != check ]] || die "Package needs configuration"
  dpkg --configure tailscale
  systemctl daemon-reload
  systemctl start tailscaled
  exit 0 ;;
 *) die "Inspect dpkg status before continuing: $state" ;;
esac
awk '$2=="/tmp" && $3=="tmpfs"{found=1} END{exit !found}' /proc/mounts || die "/tmp must be tmpfs"
(( $(mem) > 49152 )) || die "Low memory"
tmp=$(mktemp -d /tmp/erx-ts.XXXXXXXX)
cleanup() { rc=$?; rm -rf -- "$tmp"; if ((rc)); then log "Maintenance failed ($rc), see /var/log/messages"; fi; }
trap cleanup EXIT
chmod 755 "$tmp"
reserve=65536
if ((trial)); then
  # Use a disposable file on the same tmpfs as APT. Never start another daemon.
  kb=$(( $(stat -c %s /usr/sbin/tailscaled) / 1024 + 1 ))
  (( $(mem) > kb+65536 && $(avail /tmp) > kb+8192 )) || die "Insufficient room for rehearsal"
  log "Before copy: $(mem) KiB available"
  install -m 600 /usr/sbin/tailscaled "$tmp/daemon-copy"
  log "With RAM copy: $(mem) KiB available"
  reserve=53248
elif [[ $state != 'install ok installed' ]] && systemctl is-active --quiet erx-ts-rescue.service; then
  reserve=53248
fi
mkdir -p "$tmp"/{lists,archives}/partial
[[ $(sha256sum < "$base/stretch.gpg") == $(sha256sum < /usr/share/keyrings/tailscale-stretch-stable.gpg) ]] || die "Keyring mismatch"
echo "deb [arch=$arch signed-by=/usr/share/keyrings/tailscale-stretch-stable.gpg] https://pkgs.tailscale.com/stable/debian stretch main" > "$tmp/ts.list"
opts=(-o Dir::Cache::archives="$tmp/archives" -o Dir::State::lists="$tmp/lists"
 -o Dir::Etc::sourcelist="$tmp/ts.list" -o Dir::Etc::sourceparts=-
 -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= -o Acquire::Languages=none
 -o Acquire::https::Timeout=30 -o Acquire::Retries=1 -o Acquire::AllowInsecureRepositories=false)
apt-get "${opts[@]}" update
candidate=$(apt-cache "${opts[@]}" madison tailscale | awk '/pkgs[.]tailscale[.]com/ && !v {v=$3} END{print v}')
[[ $candidate =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "No verified $arch package from the stable Stretch repository"
log "Installed ${old:-none} ($state), stable $candidate"
if (( !trial )) && [[ $state == 'install ok installed' ]] && dpkg --compare-versions "$old" ge "$candidate"; then
  exit 0
fi
apt-cache "${opts[@]}" show "tailscale=$candidate" > "$tmp/meta"
field() { awk -v name="$1:" '$1==name {print $2; exit}' "$tmp/meta"; }
[[ $(field Architecture) == "$arch" ]] || die "Repository metadata architecture mismatch"
bytes=$(field Size)
size=$(field Installed-Size)
hash=$(field SHA256)
[[ $bytes =~ ^[0-9]+$ && $size =~ ^[0-9]+$ && $hash =~ ^[a-f0-9]{64}$ ]] || die "Missing package metadata"
(( size > 60000 && bytes > 10000000 )) || die "Unexpected package size"
need=$((size+12288))
free=$(avail /)
log "Flash KiB available $free, budget $need including 12 MiB reserve"
log "Download budget: $(mem) KiB available, $(((bytes+1023)/1024)) KiB archive, $reserve KiB reserved"
(( $(mem) > (bytes+1023)/1024+reserve && $(avail /tmp) > bytes/1024+8192 )) || die "Insufficient download memory"
if [[ $mode != check ]] && (( free < need )); then
  if [[ $mode == scheduled ]] && systemctl is-active --quiet erx-ts-rescue.service; then log "Recovery deferred for flash space"; exit 0; fi
  die "Insufficient flash. Check retained firmware images locally"
fi
extra=()
if ((trial)); then extra=(--reinstall); fi
apt-get "${opts[@]}" "${extra[@]}" --no-remove --no-install-recommends --download-only -y install "tailscale=$candidate"
files=("$tmp"/archives/*.deb)
[[ ${#files[@]} == 1 && -f ${files[0]} ]] || die "Expected exactly one package"
deb=${files[0]}
echo "$hash  $deb" | sha256sum -c -
[[ $(dpkg-deb -f "$deb" Architecture) == "$arch" && $(dpkg-deb -f "$deb" Package) == tailscale && $(dpkg-deb -f "$deb" Version) == "$candidate" ]] || die "Unexpected package"
log "After download: $(mem) KiB available"
(( $(mem) >= reserve )) || die "Low memory after download"
if ((trial)); then
  # Sample at one-second intervals, discard decompressed tar stream.
  dpkg-deb --fsys-tarfile "$deb" >/dev/null &
  child=$!
  low=$(mem)
  while kill -0 "$child" 2>/dev/null; do
    current=$(mem)
    if (( current < low )); then low=$current; fi
    sleep 1
  done
  wait "$child" || die "Decompression failed"
  log "Decompression sampled minimum: $low KiB available"
  (( low >= 32768 )) || die "Below 32 MiB sampled margin; review before setup"
  (( $(avail /) >= need )) || die "Flash below install budget"
  log "Rehearsal passed. No installation or service changes."
  exit 0
fi
dpkg --no-act --install "$deb"
(( $(avail /) >= need )) || die "Download verified but flash below budget"
(( $(mem) >= reserve )) || die "Low memory after download"
if [[ $mode == check ]]; then log "Preflight passed. Nothing installed"; exit 0; fi
if [[ $mode == bootstrap ]]; then mount_check; else ready; fi
busy_fw && die "Firmware maintenance pending"
touch /run/erx-ts-recover
dpkg --force-confold --install "$deb"
rm -f "$deb"
systemctl daemon-reload
if [[ $mode == bootstrap ]]; then
  systemctl enable tailscaled
  systemctl start tailscaled
  pin_daemon
  rm -f /run/erx-ts-recover
  log "Fresh installation. Follow the Tailscale login link. To resume: sudo tailscale up --accept-dns=false --accept-routes=false"
  rm -rf -- "$tmp"
  trap - EXIT
  systemctl start erx-ts.timer
  exec 9>&-
  tailscale up --accept-dns=false --accept-routes=false
  ready
  rm -f "$base/new-install"
  systemctl start erx-ts.timer
  load_schedule managed
  activate_calendar
  log "Enrollment complete. Automatic updates: $schedule"
  exit 0
fi
systemctl restart tailscaled
for attempt in {1..12}; do
  if systemctl is-active --quiet tailscaled && tailscale status --json | jq -e '.BackendState=="Running" and .Self.Online==true' >/dev/null; then
    rm -f /run/erx-ts-recover
    pin_daemon
    rm -f /run/erx-rescue/tailscaled
    log "Tailscale $candidate online"
    exit 0
  fi
  sleep 5
done
die "Package installed but online state unconfirmed. Check tailscaled status locally"
