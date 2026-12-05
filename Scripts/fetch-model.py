#!/usr/bin/env python3
import concurrent.futures
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import urllib.parse

REPO = 'FluidInference/parakeet-ultra-coreml'
REVISION = '95eaa59a39d4394f047a4dc5cce480388a60d1b6'
BASE = 'https://huggingface.co'
root = Path(sys.argv[1]) / 'parakeet-ultra-coreml'
root.mkdir(parents=True, exist_ok=True)
metadata = json.loads(subprocess.check_output(['curl', '-fsSL', '--retry', '3', f'{BASE}/api/models/{REPO}/tree/{REVISION}?recursive=true']))
files = [entry for entry in metadata if entry['type'] == 'file' and not entry['path'].startswith('.')]


def verified(path, entry):
    if not path.is_file() or path.stat().st_size != entry['size']:
        return False
    with path.open('rb') as file:
        if 'lfs' in entry:
            return hashlib.file_digest(file, 'sha256').hexdigest() == entry['lfs']['oid']
        digest = hashlib.sha1(f"blob {entry['size']}\0".encode())
        while data := file.read(65536):
            digest.update(data)
        return digest.hexdigest() == entry['oid']


def fetch(entry):
    name = entry['path']
    target = root / name
    if verified(target, entry):
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    partial = target.with_suffix(target.suffix + '.part')
    url = f'{BASE}/{REPO}/resolve/{REVISION}/{urllib.parse.quote(name)}?download=true'
    subprocess.run(['curl', '-fsSL', '--retry', '4', '--connect-timeout', '20', '-o', str(partial), url], check=True)
    if not verified(partial, entry):
        raise ValueError(f'Checksum mismatch for {name}')
    partial.replace(target)
    print(name, flush=True)


with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
    list(pool.map(fetch, files))
