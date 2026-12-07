#!/usr/bin/env python3
"""Fetch pinned, checksum-verified model assets. Note content is never uploaded."""
import hashlib
import json
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parent.parent
cache = root / 'build' / 'semantic-model'
revision = '2f5c60f0edd9bbcc9ddc4164242d7259e4bbb44e'
base = f'https://huggingface.co/Bashyfoo/paraphrase-multilingual-MiniLM-L12-v2-coreml-int8/resolve/{revision}/'
for entry in json.loads((root / 'scripts/semantic-model-manifest.json').read_text()):
    target = cache / entry['path']
    if target.is_file() and hashlib.sha256(target.read_bytes()).hexdigest() == entry['sha256']:
        continue
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_name(target.name + '.download')
    print(f"Downloading semantic model: {entry['path']}", flush=True)
    subprocess.run(['curl', '--fail', '--location', '--retry', '3', '--silent', '--show-error',
                    base + entry['path'], '--output', str(temporary)], check=True)
    if hashlib.sha256(temporary.read_bytes()).hexdigest() != entry['sha256']:
        temporary.unlink(missing_ok=True)
        raise SystemExit(f"Checksum mismatch: {entry['path']}")
    temporary.replace(target)
print('Semantic model verified (local inference, macOS 15+).')
