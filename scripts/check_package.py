"""Fail closed on differences between the release allowlist, Moon's list, ZIP and disk."""

import hashlib
import os
import stat
import subprocess
import tempfile
from pathlib import Path
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[1]
EXPECTED = set('''
moon.mod moon.pkg blocks.mbt model.mbt index.mbt segments.mbt decode.mbt range_plan.mbt
binary/moon.pkg binary/view.mbt compress/moon.pkg compress/inflate.mbt compress/zlib.mbt
conversion/moon.pkg conversion/rule.mbt writer/moon.pkg writer/writer.mbt
cmd/mdf4_inspect/moon.pkg cmd/mdf4_inspect/main.mbt cmd/mdf4_inspect/demo.mbt
LICENSE THIRD_PARTY_NOTICES.md CHANGELOG.md README.md README_ZH.md README.mbt.md
docs/design.md docs/benchmarks.md docs/conformance.md
'''.split())


def check(label, names):
    actual = set(names)
    if len(actual) != len(names) or actual != EXPECTED:
        raise SystemExit(f'{label}: duplicates={len(names)-len(actual)}, '
                         f'extra={sorted(actual-EXPECTED)}, missing={sorted(EXPECTED-actual)}')


def package(*flags):
    result = subprocess.run(['moon', 'package', *flags], cwd=ROOT, text=True,
                            stderr=subprocess.STDOUT, stdout=subprocess.PIPE)
    print(result.stdout, end='')
    result.check_returncode()
    lines = result.stdout.splitlines()
    destinations = [line.removeprefix('Package to ') for line in lines if line.startswith('Package to ')]
    if len(destinations) != 1:
        raise SystemExit('Expected exactly one Moon archive destination')
    archive = (ROOT / destinations[0]).resolve()
    if archive.parent != (ROOT / '_build/publish').resolve() or archive.suffix != '.zip':
        raise SystemExit(f'Unexpected package location {archive}')
    return lines, archive


def main():
    os.chdir(ROOT)
    lines, planned = package('--list')
    names = [line for line in lines if line and not line.startswith(
        ('Warning: ', 'Running moon check', 'Finished. moon:', 'Check passed', 'Package to '))]
    check('moon package --list', names)
    _, archive = package()
    if planned != archive:
        raise SystemExit('Different ZIP path during packaging')
    with ZipFile(archive) as bundle:
        check('ZIP', bundle.namelist())
        if bundle.testzip() is not None:
            raise SystemExit('ZIP CRC mismatch')
        for item in bundle.infolist():
            source = ROOT / item.filename
            if (source.is_symlink() or source.resolve() != source or stat.S_ISLNK(item.external_attr >> 16)
                    or item.file_size != source.stat().st_size or bundle.read(item) != source.read_bytes()):
                raise SystemExit(f'Unsafe or changed entry {item.filename}')
        sandbox = ROOT / '.oracle'
        sandbox.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='package-check-', dir=sandbox) as directory:
            bundle.extractall(directory)
            subprocess.run(['moon', 'check', '--target', 'all', '--deny-warn'], cwd=directory, check=True)
            subprocess.run(['moon', 'test', '--target', 'native', '--deny-warn'], cwd=directory, check=True)
    print(f'PASS list={len(names)} zip={len(EXPECTED)} bytes={archive.stat().st_size} '
          f'sha256={hashlib.sha256(archive.read_bytes()).hexdigest()}')


if __name__ == '__main__':
    main()
