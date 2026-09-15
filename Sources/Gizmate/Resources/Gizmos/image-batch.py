# /// script
# requires-python = ">=3.10"
# dependencies = []
# ///
"""Resize each input independently. Result files are imported by Gizmate."""
import hashlib
import json
import os
from pathlib import Path
import subprocess

request = json.loads(Path(os.environ['GIZMO_INPUT_FILE']).read_text())
inputs = request['inputs']
size = int(inputs['size'])
if not 1 <= size <= 12000:
    raise ValueError('Longest edge must be between 1 and 12000 pixels.')
files = inputs['files']
if len(files) > 100:
    raise ValueError('Choose at most 100 files per batch.')
workspace = Path(os.environ['GIZMO_WORKSPACE'])
gallery, rows, outputs = [], [], []
for index, source in enumerate(files):
    path = Path(source['path'])
    name = source.get('name') or path.name
    identifier = hashlib.sha256(f'{index}:{path}'.encode()).hexdigest()[:20]
    row = {'id': identifier, 'values': {'name': name, 'status': 'error', 'width': 0, 'height': 0, 'error': ''}}
    destination = workspace / f'resized-{index + 1}.png'
    try:
        # sips sometimes exits zero for non-images; validate the actual output.
        completed = subprocess.run(['/usr/bin/sips', '-s', 'format', 'png', '-Z', str(size), str(path), '--out', str(destination)], capture_output=True, text=True, timeout=45)
        if completed.returncode != 0 or not destination.is_file() or destination.stat().st_size == 0:
            raise ValueError('The file could not be read as an image.')
        probe = subprocess.run(['/usr/bin/sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(destination)], capture_output=True, text=True, timeout=10, check=True)
        dimensions = {}
        for line in probe.stdout.splitlines():
            key, separator, value = line.strip().partition(':')
            if separator and key in ('pixelWidth', 'pixelHeight'):
                dimensions[key] = int(value.strip())
        width, height = dimensions['pixelWidth'], dimensions['pixelHeight']
        if min(width, height) < 1:
            raise ValueError('The resized image has invalid dimensions.')
        artifact = {'path': str(destination), 'name': path.stem + '-resized.png', 'mediaType': 'image/png', 'byteCount': destination.stat().st_size}
        outputs.append(artifact)
        gallery.append({'id': identifier, 'type': 'image', 'value': artifact, 'label': name})
        row['values'].update(status='resized', width=width, height=height)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        destination.unlink(missing_ok=True)
        row['values']['error'] = str(error)[:300]
    rows.append(row)
summary = {'columns': [{'name': name, 'type': kind} for name, kind in [('name', 'text'), ('status', 'text'), ('width', 'number'), ('height', 'number'), ('error', 'text')]], 'rows': rows}
Path(os.environ['GIZMO_RESULT_FILE']).write_text(json.dumps({'outputs': {'gallery': gallery, 'summary': summary, 'files': outputs}}))
print(f'Resized {len(outputs)} of {len(files)} inputs.')
