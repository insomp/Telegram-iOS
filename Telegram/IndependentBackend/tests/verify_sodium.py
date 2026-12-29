"""Verify the offline browser bundle and notices, optionally rebuild on Linux x64."""
import argparse
from base64 import b64encode
from hashlib import sha256, sha512
from io import BytesIO
import json
from pathlib import Path
import platform
import subprocess
import tarfile
from tempfile import TemporaryDirectory

WEB = Path(__file__).resolve().parents[1] / 'web'
SODIUM = '9ab66a6ea9b52ce1400942e7834c2078e3c49bd0609ebec87a127430c0f40989'
LICENSE = 'ce7b8ba14db085aadb72359226ccf7273225db31dad653242a7726a10dabbbd4'
# Exact npm tarballs. Verify before unpacking any input or running esbuild.
PACKAGES = {
    'libsodium-sumo@0.9.0': (
        '8Q/TK6ICIeYXlB5PjUeRQSblkw8CyhKSwnf+v1+SvlVnbgJ+uALCmDGsQPOZ+yLRALrXaMCEYVum4cjxleutbQ==',
        ('package.json', 'LICENSE', 'dist/modules-sumo/libsodium-sumo.js')),
    'libsodium-wrappers-sumo@0.9.0': (
        'xeJwU3fkt24Fk6PvRv/nQxuxROjdZRr7PgA0P9n1XXpgKlwxjrF0m5ykjtlWAO4GiDi1FRw9oSqOKPatowRHFQ==',
        ('package.json', 'LICENSE', 'dist/modules-sumo/libsodium-wrappers.js')),
    '@esbuild/linux-x64@0.28.2': (
        '4xTZr1FUmSoQW4XIWmit3tzQrUTZM+N3P0XV8xROKYF50XfI7xeO90+1bZvNwxIufQ9hDQVRJH5YhgPVF8A/HQ==',
        ('bin/esbuild',)),
}


def check(path, expected):
    if sha256(path.read_bytes()).hexdigest() != expected:
        raise SystemExit(f'Unexpected SHA-256 for {path.name}. Check the version and LF line endings.')


def rebuild(root):
    if (platform.system(), platform.machine()) != ('Linux', 'x86_64'):
        raise SystemExit('The pinned esbuild binary requires Linux x64.')
    modules = root / 'node_modules'
    archives = subprocess.check_output(
        ['npm', 'pack', '--ignore-scripts', '--json', *PACKAGES], cwd=root)
    metadata = json.loads(archives)
    if len(metadata) != len(PACKAGES) or {p['id'] for p in metadata} != PACKAGES.keys():
        raise SystemExit('Unexpected npm package list.')
    for package in metadata:
        digest, files = PACKAGES[package['id']]
        data = (root / Path(package['filename']).name).read_bytes()
        if b64encode(sha512(data).digest()).decode() != digest:
            raise SystemExit('Unexpected npm tarball digest.')
        target = modules / package['id'].rsplit('@', 1)[0]
        with tarfile.open(fileobj=BytesIO(data), mode='r:gz') as archive:
            for name in files:
                output = target / name
                output.parent.mkdir(parents=True, exist_ok=True)
                output.write_bytes(archive.extractfile('package/' + name).read())
    for name in ('libsodium-sumo', 'libsodium-wrappers-sumo'):
        check(modules / name / 'LICENSE', LICENSE)
    entry = root / 'libs.cjs'
    entry.write_bytes(b'window.sodium=require("libsodium-wrappers-sumo");\n')
    executable = modules / '@esbuild/linux-x64/bin/esbuild'
    executable.chmod(0o700)
    subprocess.run([executable, entry.name, '--bundle', '--minify', '--platform=browser',
                    '--external:node:*', '--outfile=sodium.js'], cwd=root, check=True)
    check(root / 'sodium.js', SODIUM)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rebuild', action='store_true', help='Fetch the pinned npm tarballs and compare the build.')
    args = parser.parse_args()
    check(WEB / 'sodium.js', SODIUM)
    check(WEB / 'SODIUM-LICENSE.txt', LICENSE)
    check(WEB / 'WRAPPERS-LICENSE.txt', LICENSE)
    print('PASS bundled sodium.js and both ISC notices')
    if args.rebuild:
        with TemporaryDirectory() as folder:
            rebuild(Path(folder))
        print('PASS pinned npm sources reproduce the bundle and both notices')
