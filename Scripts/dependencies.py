"""Verify vendored source, or update one product from a tag, branch or commit."""
import hashlib
import json
from pathlib import Path
import os
import subprocess
import sys
import tempfile

os.chdir(Path(__file__).resolve().parents[1])
lock = Path('Dependencies.json')
packages = json.loads(lock.read_text())

def checksum(data):
    return hashlib.sha256(data).hexdigest()

def verify():
    for name, pin in packages.items():
        for filename, expected in pin['files'].items():
            path = Path('Vendor', name, filename)
            if checksum(path.read_bytes()) != expected:
                raise SystemExit(f'{path} differs from {pin["revision"]}. Review before updating.')
        print(name, pin['revision'])

def update(name, ref):
    if name not in packages or not ref or ref.startswith('-'):
        raise SystemExit('Provide a product name and a Git tag, branch or full commit ID.')
    target = Path('Vendor', name)
    pin = packages[name]
    with tempfile.TemporaryDirectory() as tmp:
        def git(*args):
            return subprocess.check_output(['git','-C',tmp,*args])
        git('init','-q')
        git('fetch','--quiet','--no-tags','--depth=1',
            f'https://github.com/srgtcauliflour/{name}.git',ref)
        revision = git('rev-parse','FETCH_HEAD^{commit}').decode().strip()
        # Fetch the entire allowlist before touching tracked files.
        files = {p:git('show',revision+':'+p) for p in pin['files']}
    for filename,data in files.items():
        (target / filename).write_bytes(data)
    pin['revision'] = revision
    pin['files'] = {p: checksum(data) for p,data in files.items()}
    lock.write_text(json.dumps(packages, indent=2)+'\n')
    verify()
    print('Review git diff, run bash Scripts/test.sh, then build and run the simulator.')

def bundle(path):
    # The iOS 12 JS engine predates globalThis, optional chaining and ??.
    # Limit substitutions to known syntax. Never change the vendored JS.
    js = Path('Vendor/CauliGlyph/cauliglyph.js').read_text()
    for before, after in [
        ('globalThis.crypto?.subtle','(globalThis.crypto && globalThis.crypto.subtle)'),
        ('globalThis.performance?.now()??Date.now()', '(globalThis.performance ? globalThis.performance.now() : Date.now())'),
        ("best?.stage??'calibration'", "(best ? best.stage : 'calibration')"),
        ("assembly.first?.total??'?'", "(assembly.first ? assembly.first.total : '?')"),
        ('catch{}', 'catch(ignored){}')
    ]:
        js = js.replace(before,after)
    # Optional acceleration hook. The public readOptical API is always
    # retained for recovery and for revisions without this internal helper.
    if 'function frameData(values,depth,attempt)' in js:
        js = js.replace('return Object.freeze({encode,decode,readOptical,',
                        'return Object.freeze({frameData,encode,decode,readOptical,')
    if '?.' in js or '??' in js:
        raise SystemExit('Review new JS syntax for iOS 12 compatibility.')
    path.write_text('var globalThis=this;\n'+js+'\n'+Path('App/GlyphBridge.js').read_text())

verify()
if len(sys.argv) == 4 and sys.argv[1] == 'update':
    update(*sys.argv[2:])
elif len(sys.argv) == 3 and sys.argv[1] == 'bundle':
    bundle(Path(sys.argv[2]))
elif len(sys.argv) != 1:
    raise SystemExit('Usage: dependencies.py [update CauliCore|CauliGlyph REF | bundle OUTPUT]')
