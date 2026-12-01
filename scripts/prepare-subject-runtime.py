#!/usr/bin/env python3
"""Prepare pinned official llama.cpp helpers; public downloads need no credentials."""
import hashlib, json, os, shutil, subprocess, tarfile, tempfile, urllib.request
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / '.build' / 'subject-downloads'
DEST = ROOT / '.build' / 'SubjectRuntime'
TAG = 'b8180'
DIGESTS = {'x64': '45f95b68ae8cf1d23a59063cd0c26ee11ce059e060a24f9d1a312aa6634f117c',
           'arm64': '3ffaaddfb62e6f45d4275106adc80e4806d07d4fc790e1784eec3b51e988213e'}
FILES = ['llama-completion'] + ['lib' + n + '.0.dylib' for n in ['llama', 'ggml', 'ggml-base', 'ggml-cpu', 'ggml-blas', 'ggml-rpc']]
def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024 * 1024), b''): h.update(block)
    return h.hexdigest()
def main():
    marker = DEST / 'manifest.json'
    if marker.exists():
        data = json.loads(marker.read_text())
        if data.get('release') == TAG and os.access(DEST/'llama-completion', os.X_OK) and all((DEST/n).exists() and digest(DEST/n) == h for n,h in data['files'].items()):
            print('Subject runtime verified: llama.cpp ' + TAG); return
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='voice-subject-runtime-', dir='/private/tmp') as temporary:
        work = Path(temporary)
        roots = {}
        for arch, expected in DIGESTS.items():
            archive = CACHE / (arch + '.tar.gz')
            # Reuse an already verified local qualification download if present.
            qualified = ROOT / '.build' / 'subject-validation' / (arch + '.tar.gz')
            if not archive.exists() and qualified.exists(): shutil.copyfile(qualified, archive)
            if not archive.exists() or digest(archive) != expected:
                pending = archive.with_suffix('.download')
                try:
                    urllib.request.urlretrieve(f'https://github.com/ggml-org/llama.cpp/releases/download/{TAG}/llama-{TAG}-bin-macos-{arch}.tar.gz', pending)
                    if digest(pending) != expected: raise RuntimeError('Runtime checksum mismatch: ' + arch)
                    os.replace(pending, archive)
                finally: pending.unlink(missing_ok=True)
            extract = work / arch
            with tarfile.open(archive) as tar:
                for member in tar.getmembers():
                    target = (extract / member.name).resolve()
                    if not target.is_relative_to(extract.resolve()): raise RuntimeError('Unsafe runtime archive path')
                    if member.issym() and not (target.parent / member.linkname).resolve().is_relative_to(extract.resolve()): raise RuntimeError('Unsafe runtime symlink')
                tar.extractall(extract)
            roots[arch] = extract / ('llama-' + TAG)
        output = work / 'output'; output.mkdir()
        for name in FILES:
            subprocess.run(['/usr/bin/lipo', '-create', str(roots['x64']/name), str(roots['arm64']/name), '-output', str(output/name)], check=True)
        # Only the Apple Silicon release uses Metal; this auxiliary dylib is arm64.
        shutil.copyfile(roots['arm64']/'libggml-metal.0.dylib', output/'libggml-metal.0.dylib')
        for path in output.iterdir():
            path.chmod(0o755)
            listing = subprocess.check_output(['/usr/bin/otool', '-l', str(path)], text=True)
            if 'path @loader_path ' not in listing:
                subprocess.run(['/usr/bin/install_name_tool', '-add_rpath', '@loader_path', str(path)], check=True)
            # Development copies remain runnable after lipo/install_name_tool.
            # Distribution replaces this ad hoc signature with the app identity.
            subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-', str(path)], check=True)
        (output/'manifest.json').write_text(json.dumps({'release':TAG,'files':{p.name:digest(p) for p in output.iterdir()}}, indent=2))
        DEST.mkdir(parents=True, exist_ok=True)
        for p in output.iterdir():
            shutil.copyfile(p, DEST/p.name)
            (DEST/p.name).chmod(0o644 if p.name == "manifest.json" else 0o755)
    print('Prepared universal subject runtime: llama.cpp ' + TAG)
if __name__ == '__main__': main()
