"""Update the README's version-pinned GitHub command and SHA256SUMS."""
import hashlib
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
script = root / 'edgeos-tailscale.sh'
repo = sys.argv[1] if len(sys.argv) == 2 else 'HaxNobody/tailscale-edgeos-auto'
if not re.fullmatch(r'[a-zA-Z0-9-][a-zA-Z0-9-]*/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*', repo):
    sys.exit('Expected GitHub owner/repository')
raw = script.read_bytes()
tag = re.search(rb'Tailscale for EdgeOS (v[0-9.]+)', raw)[1].decode()
digest = hashlib.sha256(raw).hexdigest()
url = f'https://raw.githubusercontent.com/{repo}/{tag}/{script.name}'
cmd = f"""sudo /bin/bash -c 'set -e; umask 077; f=$(mktemp /tmp/edgeos-ts.XXXXXX); trap "rm -f -- $f" EXIT; curl -fsSL --proto "=https" --proto-redir "=https" "{url}" -o "$f"; echo "{digest}  $f" | sha256sum -c -; /bin/bash "$f" install'"""
subprocess.run(['bash','-n','-c',cmd], check=True)
p = root / 'README.md'
text, count = re.subn(r'(?s)<!-- install -->.*?<!-- /install -->',
    f'<!-- install -->\n```sh\n{cmd}\n```\n<!-- /install -->', p.read_text())
if count != 1:
    sys.exit('Missing or duplicate command marker')
p.write_text(text)
(root / 'SHA256SUMS').write_text(f'{digest}  {script.name}\n')
print(cmd)
