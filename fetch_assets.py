from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from hashlib import sha256
import json, subprocess
root = Path(__file__).resolve().parent
target = root / 'Engine'
target.mkdir(exist_ok=True)
def fetch(record):
    name, item = record
    final = target / name
    if final.exists() and sha256(final.read_bytes()).hexdigest() == item['sha256']:
        return
    part = final.with_suffix(final.suffix + '.part')
    subprocess.run(['curl', '-fLsS', '--retry', '3', '--max-time', '180', item['url'], '-o', str(part)], check=True)
    if sha256(part.read_bytes()).hexdigest() != item['sha256']:
        part.unlink()
        raise ValueError('Checksum mismatch for ' + name)
    part.replace(final)
with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(fetch, json.loads((root/'assets.json').read_text()).items()))
