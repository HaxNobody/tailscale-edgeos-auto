import tempfile, subprocess as sp, pathlib as p, re, os
src=(p.Path(__file__).resolve().parents[1]/'edgeos-tailscale.sh').read_text()
# Mocked filesystem and commands. Run without privileges in a disposable Linux workspace.
if os.geteuid()==0: raise SystemExit('Run tests as an unprivileged user')
for board,debarch in [('e50','mipsel'),('e100','mips'),('e200','mips'),('e300','mips'),('e1000','mips')]:
 for case in ['mismatch-arch','missing-family','wrong-deb','fresh','jamesog','managed','mismatch','unknown','keyfail','nostate','existing','space','firmware','recovery']:
  with tempfile.TemporaryDirectory() as d:
   t=p.Path(d)
   def f(s,v='x'):
    a=t/s;a.parent.mkdir(parents=True,exist_ok=True);a.write_text(v);return a
   def link():
    (t/'var/lib').mkdir(parents=True,exist_ok=True)
    (t/'var/lib/tailscale').symlink_to(t/'config/tailscale/state')
   for n in ['usr/lib/apt/methods/https','run/file','tmp/file','etc/version','var/file']:f(n)
   f('etc/version','EdgeRouter.ER-'+('e999' if case=='missing-family' else board)+'.v3.0.1.5862409')
   f('proc/mounts','x /tmp tmpfs rw\nx /run tmpfs rw\n')
   f('proc/meminfo','MemAvailable: 138000')
   if case=='existing':f('var/lib/tailscale/tailscaled.state','existing')
   if case=='firmware':f('var/run/upgrading')
   if case not in ['wrong-deb','fresh','keyfail','space','firmware','existing']:
    f('config/tailscale/stretch.gpg')
    f('config/scripts/firstboot.d/tailscale.sh','var-lib-tailscale.mount post-config.d/tailscale.sh')
    hook='exec /config/tailscale/erx-tailscale.sh boot' if case in ['managed','recovery'] else 'var-lib-tailscale.mount install-packages'
    if case=='unknown':hook='custom'
    f('config/scripts/post-config.d/tailscale.sh',hook.replace('/config/',d+'/config/'))
    if case=='managed':f('config/tailscale/auto')
    f('usr/sbin/tailscaled').chmod(0o700)
    f('etc/default/tailscaled','PORT=4444')
    if case!='nostate':f('config/tailscale/state/tailscaled.state','identity')
    if case=='mismatch':f('var/lib/tailscale/tailscaled.state','other')
    else:link()
   s=src.replace('$EUID == 0','1 == 1').replace('&& ! -L $live','')
   s=re.sub(r'(?<![a-zA-Z0-9$])/(config|usr/sbin|usr/share|etc|var|tmp|proc|run|root.dev)(?=/)',lambda m:d+m[0],s)
   s=s.replace('avail() { df','avail() { echo '+('30000' if case=='space' else '120000')+';return; df')
   s=s.replace('base=', '''D='''+d+'''
 logger(){ :; }
 gpg(){ if [[ $2 == --dearmor ]]; then cat;return;fi; if [[ $2 == --export ]]; then echo key;fi; }
 curl(){ echo data; }
 dpkg(){ case $1 in --print-architecture) echo "$DEBARCH";; --force-confold) echo INSTALL >> "$D/events";touch "$D/usr/sbin/tailscaled";; esac; }
 dpkg-query(){ [[ -f $D/usr/sbin/tailscaled ]] || return 1; if [[ $2 == *Status* ]];then echo 'install ok installed';else echo 1.106.6;fi; }
 apt-get(){ if [[ $1 != update ]];then touch "$tmp/archives/test.deb";fi; }
 apt-cache(){ echo "tailscale | 1.106.6 | pkgs.tailscale.com";echo "Architecture: $DEBARCH";echo "Size: 36100000";echo "Installed-Size: 75500";echo "SHA256: $(sha256sum </dev/null | cut -d' ' -f1)"; }
 dpkg-deb(){ case $3 in Package) echo tailscale;; Version) echo 1.106.6;; Architecture) echo "$ACTUAL";; esac; }
 systemctl(){
  echo "$*" >> "$D/events"
  if [[ $1 == start && $2 == var-lib-tailscale.mount && ! -L $live ]]; then rmdir "$live" && ln -s "$base/state" "$live";fi
 }
 tailscale(){ echo "tailscale $*" >> "$D/events"; echo new > "$statefile"; }
 base=''')
   if case=='keyfail':s=s.replace('then echo key','then :')
   (t/'usr/sbin').mkdir(parents=True,exist_ok=True)
   sc=f('test',s)
   def run(mode,*args):
    return sp.run(['bash',str(sc),mode,*args],stdin=sp.DEVNULL,env=dict(os.environ,DEBARCH='arm64' if case=='mismatch-arch' else debarch,ACTUAL='arm64' if case=='wrong-deb' else debarch),capture_output=True,text=True,timeout=6)
   r=run('install')
   print(board,case,r.returncode)
   assert (r.returncode==0)==(case in ['fresh','jamesog','managed','recovery'])
   if r.returncode:
    if case=='wrong-deb': assert 'Unexpected package' in r.stdout, r.stdout
    continue
   events=(t/'events').read_text()
   assert ('tailscale up' in events)==(case=='fresh')
   assert ('INSTALL' in events)==(case=='fresh')
   assert (t/'config/tailscale/state/tailscaled.state').read_text().strip()==('new' if case=='fresh' else 'identity')
   assert (t/'config/tailscale/auto').exists()==(case=='managed')
   assert not (t/'config/scripts/firstboot.d/tailscale.sh').exists()
   assert run('install').returncode==0
   assert run('boot').returncode==0
   policy=t/'config/tailscale/update-schedule'
   timer=t/'etc/systemd/system/erx-ts-update.timer'
   assert policy.read_text().strip()==('off' if case=='recovery' else 'daily 03:00')
   if case!='recovery':
    assert 'OnCalendar=*-*-* 03:00:00' in timer.read_text()
   if case=='managed':
    assert run('schedule','weekly','Sat','02:45').returncode==0
    assert run('install').returncode==0
    assert run('boot').returncode==0
    assert 'OnCalendar=Sat *-*-* 02:45:00' in timer.read_text()
    for bad in ['daily 24:59','daily 12:60','weekly Xxx 00:00','off; exit','daily 03:00\nX=oops']:
     assert run('schedule',bad).returncode!=0
    assert policy.read_text().strip()=='weekly Sat 02:45'
    assert run('disable').returncode==0
    assert not timer.exists()
    assert run('install').returncode==0 and policy.read_text().strip()=='off'
    assert run('enable').returncode==0 and timer.exists()
    assert run('schedule','daily','22:37').returncode==0
    assert 'OnCalendar=*-*-* 22:37:00' in timer.read_text()
   if case=='recovery':
    old=t/'root.dev/w.o/usr/sbin/tailscaled'
    old.parent.mkdir(parents=True)
    (t/'usr/sbin/tailscaled').rename(old)
    s=s.replace('/root.dev/w.o'+d,d+'/root.dev/w.o').replace('systemctl(){','systemctl(){ if [[ $1 == is-active ]]; then grep -q "start erx-ts-rescue.service" "$D/events";return;fi;').replace('echo 120000;return; df','echo 25000;return; df')
    sc.write_text(s)
    r=run('scheduled')
    print('recovery run',r.returncode,r.stdout[-180:],r.stderr[:120])
    assert r.returncode==0 and 'RAM rescue daemon started' in r.stdout
