"""Offline two-way MDF comparison. Every mismatch, timeout or child error fails the run."""

import json
import logging
import math
import os
import struct
import subprocess
from collections import Counter
from pathlib import Path

import asammdf
import numpy as np
from asammdf import MDF, Signal
from asammdf.blocks.conversion_utils import from_dict
from asammdf.blocks.v4_blocks import ChannelConversion, EventBlock


ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / '.oracle'
CLI = ROOT / '_build/native/release/build/cmd/mdf4_inspect/mdf4_inspect.exe'
COUNTS = Counter()
TYPES = ('u1', 'i1', 'u2', 'i2', 'u4', 'i4', 'u8', 'i8', 'f4', 'f8')
KINDS = (0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11)


def require(condition, *details):
    if not condition:
        raise AssertionError(details)


class OracleLog(logging.Handler):
    def emit(self, record):
        if record.levelno >= logging.ERROR:
            raise RuntimeError(record.getMessage())


def cli(*args, expected=0):
    run = subprocess.run([CLI, *map(str, args)], capture_output=True, timeout=30, text=True)
    require(run.returncode == expected and not run.stderr, args, run.returncode, run.stderr, run.stdout[:700])
    return json.loads(run.stdout) if run.stdout else None


def put(data, offset, fmt, *values):
    struct.pack_into('<' + fmt, data, offset, *values)


def word(data, offset):
    return struct.unpack_from('<Q', data, offset)[0]


def link(data, block, index):
    return word(data, block + 24 + 8 * index)


def append_block(data, tag, links, body):
    data.extend(bytes(-len(data) % 8))
    at = len(data)
    data.extend(struct.pack('<4sIQQ', tag, 0, 24 + len(links) * 8 + len(body), len(links)))
    data.extend(struct.pack(f'<{len(links)}Q', *links))
    data.extend(body)
    return at


def text_conversion(data, kind):
    texts = [b'up', b'down'] if kind == 9 else [b'up', b'yes', b'down', b'no', b'other']
    params = [4.5, 6.5, -1.0] if kind == 9 else []
    links = [append_block(data, b'##TX', [], text.ljust(8, b'\0')) for text in texts]
    body = struct.pack('<BBHHHdd', kind, 0, 0, len(links), len(params), 0, 0)
    return append_block(data, b'##CC', [0] * 4 + links, body + struct.pack(f'<{len(params)}d', *params))


def enrich(path, seed):
    """Set legal layouts that append() does not emit. Both readers reopen these exact bytes."""
    with MDF(path) as oracle:
        nodes = {cn.name: cn.address for cn in oracle.groups[0].channels}
    data = bytearray(path.read_bytes())
    for kind in (9, 10):
        put(data, nodes[f'cc{kind}'] + 56, 'Q', text_conversion(data, kind))
    data[nodes['binary_sd'] + 90] = 10
    at = nodes['bits']
    data[at + 91] = 1 + seed % 5
    put(data, at + 96, 'I', 11)
    path.write_bytes(data)


def conversions():
    table = dict(raw_0=0, phys_0=3, raw_1=4, phys_1=7, raw_2=10, phys_2=19)
    return {
        1: dict(a=0.25, b=-8.0),
        2: dict(P1=1., P2=2., P3=3., P4=0., P5=1., P6=10.),
        4: dict(table, interpolation=True),
        5: table,
        6: dict(lower_0=0., upper_0=3., phys_0=5., lower_1=5., upper_1=9., phys_1=7., default=10.),
        7: dict(val_0=0, text_0=b'idle', val_1=3, text_1=b'run', default_addr=b'unknown'),
        8: dict(lower_0=1, upper_0=3, text_0=b'on', lower_1=5, upper_1=8, text_1=b'hot', default_addr=b'other'),
        11: ChannelConversion(conversion_type=11, val_param_nr=2, mask_0=1, mask_1=2,
                              text_0=from_dict(dict(val_0=1, text_0=b'on', default_addr=b'off')),
                              text_1=from_dict(dict(val_0=2, text_0=b'high', default_addr=b'low'))),
    }


def synthesize(path, seed):
    version = ('4.10', '4.20')[seed % 2]
    rows = 33 + seed % 51
    ticks = np.arange(rows)
    times = ticks.astype('f8') / 32
    rng = np.random.default_rng(seed)
    signals = []

    def add(name, values, **kwargs):
        signals.append(Signal(values, times, name=name, **kwargs))

    for index, name in enumerate(TYPES):
        dtype = np.dtype(('>' if (index + seed) % 2 else '<') + name)
        if name[0] == 'f':
            values = rng.normal(size=rows).astype(dtype)
        else:
            values = np.frombuffer(rng.bytes(rows * dtype.itemsize), dtype=dtype).copy()
            values[0:2] = [np.iinfo(dtype).min, np.iinfo(dtype).max]
        add(name, values, unit='V', invalidation_bits=(ticks % 7 == 1) if name == 'i2' else None)
    add('bits', rng.integers(0, 65536, size=rows, dtype='u2'))
    add('packet', rng.integers(0, 256, size=(rows, 7), dtype='u1'))
    for kind, conversion in conversions().items():
        values = ((ticks + seed) % 12).astype('f8' if kind == 6 else 'u2')
        add(f'cc{kind}', values, conversion=conversion)
    for kind in (9, 10):
        add(f'cc{kind}', np.resize(np.array([b'up', b'down', b'n/a']), rows), encoding='utf-8')
    add('binary_sd', np.array([bytes([3, row + 1, 201]) for row in range(rows)]), encoding='latin-1')
    add('unicode', np.resize(np.array([text.encode() for text in ('Laden', '温度', 'é')]), rows), encoding='utf-8')
    with MDF(version=version) as oracle:
        oracle.append(signals, common_timebase=True)
        event = EventBlock()
        event.name = f'trigger-{seed}'
        oracle.events.append(event)
        oracle.attach(f'run {seed}'.encode(), file_name='note.bin', compression=False)
        if seed % 4 < 2:
            oracle.configure(write_fragment_size=1300)
        oracle.save(path, overwrite=True, compression=seed % 3)
    enrich(path, seed)


def interleave(path, seed):
    width = (1, 2, 4, 8)[seed % 4]
    with MDF(version='4.10') as oracle:
        for group in range(2):
            times = np.arange(22 + group + seed, dtype='f8') / 16
            data = (times * 80 + seed).astype('i2' if group == 0 else 'u4')
            oracle.append([Signal(data, times, name=f'bus{group}')])
        oracle.save(path, overwrite=True)
    data = bytearray(path.read_bytes())
    first = link(data, 64, 0)
    second = link(data, first, 0)
    groups = [link(data, dg, 1) for dg in (first, second)]
    rows = []
    for number, (dg, cg) in enumerate(zip((first, second), groups, strict=True), 1):
        dt = link(data, dg, 2)
        stride = struct.unpack_from('<I', data, cg + 96)[0]
        put(data, cg + 72, 'Q', number)
        rows.append([number.to_bytes(width, 'little') + data[pos:pos + stride]
                     for pos in range(dt + 24, dt + word(data, dt + 8), stride)])
    merged = b''.join(row[index] for index in range(max(map(len, rows))) for row in rows if index < len(row))
    put(data, first + 24, 'Q', 0)
    put(data, groups[0] + 24, 'Q', groups[1])
    put(data, first + 40, 'Q', append_block(data, b'##DT', [], merged))
    data[first + 56] = width
    path.write_bytes(data)


def compare(actual, expected, context):
    if isinstance(expected, np.ndarray):
        expected = {'hex': expected.tobytes().hex()}
    elif isinstance(expected, (bytes, np.bytes_)):
        expected = expected.decode('utf-8')
    if isinstance(expected, (float, np.floating)):
        valid = isinstance(actual, (float, int)) and math.isclose(actual, expected, rel_tol=0, abs_tol=1e-6)
        if valid:
            COUNTS['read_max_abs_error'] = max(COUNTS['read_max_abs_error'], abs(actual - float(expected)))
    elif isinstance(expected, (int, np.integer)):
        valid = type(actual) is int and actual == int(expected)
    else:
        valid = actual == expected
    require(valid, context, actual, expected)


def check_reader(path):
    result = cli('read-all', path)
    meta = result['index']
    data = path.read_bytes()
    root = link(data, link(data, 64, 0), 2)
    if data[root:root + 4] == b'##HL':
        COUNTS['hl'] += 1
        root = link(data, root, 0)
    if data[root:root + 4] == b'##DL':
        COUNTS['dl'] += 1
        root = link(data, root, 1)
    if data[root:root + 4] == b'##DZ':
        COUNTS[f'dz_{data[root + 26]}'] += 1
    else:
        require(data[root:root + 4] == b'##DT', path, root)
        COUNTS['dt'] += 1
    if meta['groups'][0]['record_id_bytes']:
        COUNTS['interleaved'] += 1
    with MDF(path) as oracle:
        require(meta['history'] == len(oracle.file_history), path, meta['history'])
        require(meta['events'] == [event.name for event in oracle.events], path, meta['events'])
        require(meta['attachments'] == [str(item.file_name) for item in oracle.attachments], path, meta['attachments'])
        channels = [(gi, ci, cn) for gi, group in enumerate(oracle.groups) for ci, cn in enumerate(group.channels)]
        for (gi, ci, cn), series in zip(channels, result['series'], strict=True):
            kind = cn.conversion.conversion_type if cn.conversion else 0
            require((cn.name, kind, cn.bit_count, cn.data_type) == (series['name'], series['cc'], series['width'], series['dtype']), path, cn.name, series['name'], kind)
            raw = oracle.get(group=gi, index=ci, raw=True, ignore_invalidation_bits=True)
            phys = oracle.get(group=gi, index=ci, raw=False, ignore_invalidation_bits=True)
            require(raw.unit == series['unit'], path, cn.name, raw.unit, series['unit'])
            for row, (sample, original, converted) in enumerate(zip(series['samples'], raw.samples, phys.samples, strict=True)):
                context = (path.name, gi, cn.name, row)
                compare(sample['raw'], original, (*context, 'raw'))
                compare(sample['physical'], converted, (*context, 'physical'))
                invalid = raw.invalidation_bits is not None and bool(raw.invalidation_bits[row])
                require(sample['invalid'] is invalid, context, 'invalidation')
                COUNTS['invalid_flags'] += invalid
                COUNTS['read_samples'] += 1
            if cn.name == 'i2':
                window = cli('dump-window', path, cn.name, '--start', 4, '--count', 24)
                require(window['samples'] == series['samples'][4:28], path, 'sparse invalidation mismatch')
                COUNTS['sparse_windows'] += 1
                COUNTS['sparse_samples'] += len(window['samples'])
            COUNTS[f'cc_{kind}'] += 1
            COUNTS['read_channels'] += 1
    COUNTS['read_files'] += 1
    COUNTS[f"version_{meta['version']}"] += 1


def check_writer(path, seed):
    mode = ('dt', 'dz', 'transpose')[seed % 3]
    cli('write-demo', path, seed, mode)
    data = path.read_bytes()
    dg = link(data, 64, 0)
    for _ in range(2):
        block = link(data, dg, 2)
        require(data[block:block + 4] == (b'##DT' if mode == 'dt' else b'##DZ'), path, mode)
        if mode != 'dt':
            require(data[block + 26] == int(mode == 'transpose'), path, 'zip type')
        dg = link(data, dg, 0)
    with MDF(path) as oracle:
        require(oracle.version == '4.10' and len(oracle.groups) == 2 and oracle.file_history, path)
        for gi, group in enumerate(oracle.groups):
            require(len(group.channels) == 6 and group.channel_group.acq_source is not None, path, gi)
            rows = 17 + seed % 31 + 3 * gi
            ticks = np.arange(rows)
            for ci, cn in enumerate(group.channels):
                index = ci - 1
                raw = oracle.get(group=gi, index=ci, raw=True)
                phys = oracle.get(group=gi, index=ci, raw=False)
                if ci == 0:
                    require(cn.channel_type == 2 and cn.name == 'time', path, gi)
                    values = ticks / 128
                else:
                    require(cn.name == f'sensor_{gi}_{index}' and raw.unit == 'V', path, cn.name)
                    values = (ticks * 7 + seed * 3 + index) % 101
                    values = values / 8 - 4 if index == 4 else values - gi * 50
                    width = (8, 16, 32, 64, 32 if gi == 0 else 64)[index]
                    dtype = (4 if index == 4 else gi * 2) + (seed + index + gi) % 2
                    require((cn.bit_count, cn.data_type) == (width, dtype), path, cn.name, 'dtype')
                expected = values
                if index == 1:
                    expected = values / 4 - 2
                if index == 2:
                    knots = np.array([-60., 0., 100.])
                    levels = np.array([1., 3., 13.])
                    expected = (np.interp(values, knots, levels) if seed % 2 == 0 else
                                levels[np.abs(values[:, None] - knots).argmin(axis=1)])
                np.testing.assert_array_equal(raw.samples, values)
                np.testing.assert_array_equal(raw.timestamps, ticks / 128)
                np.testing.assert_allclose(phys.samples, expected, rtol=0, atol=1e-6)
                COUNTS['write_max_abs_error'] = max(COUNTS['write_max_abs_error'], float(np.max(np.abs(phys.samples - expected))))
                COUNTS['write_channels'] += 1
                COUNTS['write_samples'] += rows
    COUNTS['write_files'] += 1
    COUNTS['write_' + mode] += 1


def mutations():
    base = (WORK / 'read-2.mf4').read_bytes()
    dg = link(base, 64, 0)
    cg = link(base, dg, 1)
    cn = link(base, cg, 1)
    dz = link(base, dg, 2)
    fh = link(base, 64, 1)
    ev = link(base, 64, 4)
    attachment = link(base, 64, 3)
    with MDF(WORK / 'read-2.mf4') as oracle:
        nodes = {item.name: item.address for item in oracle.groups[0].channels}
    cc = link(base, nodes['cc11'], 4)
    bits = nodes['bits']
    for length in (0, 1, 7, 8, 12, 27, 30, 63, 64, 67, 87, 88, 103, 167, 168, dz + 23, len(base) - 1):
        yield 'truncated', base[:length]
    for at in (0, 8, 28, 64, dg, cg, cn, cc, dz, fh, ev, attachment):
        damaged = bytearray(base)
        damaged[at] ^= 0x7f
        yield 'signature', damaged
    for at in (dg, cg, cn, fh, ev, attachment, cc):
        damaged = bytearray(base)
        put(damaged, at + (56 if at == cc else 24), 'Q', at)
        yield 'cycle', damaged
    for at, fmt, value in [
        (64 + 24, 'Q', 65), (64 + 24, 'Q', 2**64 - 1), (64 + 8, 'Q', 23),
        (dg + 16, 'Q', 2**30), (dg + 56, 'B', 5), (cg + 80, 'Q', 2**50),
        (cg + 96, 'I', 0), (cg + 100, 'I', 2**31), (cn + 90, 'B', 99),
        (bits + 91, 'B', 8), (bits + 92, 'I', 2**32 - 1), (bits + 96, 'I', 65),
        (bits + 96, 'I', 0), (cn + 96, 'I', 24), (nodes['i2'] + 104, 'I', 63),
        (cc + 72, 'B', 99), (cc + 76, 'H', 100), (cc + 78, 'H', 0),
        (attachment + 88, 'Q', 2**42), (dz + 26, 'B', 5), (dz + 28, 'I', 0),
        (dz + 32, 'Q', 2**50), (dz + 40, 'Q', 2**50), (dz + 24, 'H', 0),
    ]:
        damaged = bytearray(base)
        put(damaged, at, fmt, value)
        yield 'field', damaged
    for at in (dz + 48, dz + 49, dz + 50, dz + 53, dz + 57, dz + word(base, dz + 8) - 1):
        damaged = bytearray(base)
        damaged[at] ^= 0xff
        yield 'zlib', damaged
    data = (WORK / 'read-0.mf4').read_bytes()
    dl = link(data, link(data, 64, 0), 2)
    for offset, value in ((24, dl), (32, dl), (40, 0), (8, 32)):
        damaged = bytearray(data)
        put(damaged, dl + offset, 'Q', value)
        yield 'list', damaged
    data = bytearray((WORK / 'unsorted-0.mf4').read_bytes())
    dt = link(data, link(data, 64, 0), 2)
    data[dt + 24] = 77
    yield 'record_id', data


def check_negatives():
    seen = set()
    for index, (category, payload) in enumerate(mutations()):
        require(bytes(payload) not in seen, 'duplicate negative', index)
        seen.add(bytes(payload))
        path = WORK / f'bad-{index}-{category}.mf4'
        path.write_bytes(payload)
        failure = cli('validate', path, expected=1)
        require(failure['error'] == 'MdfError' and failure['block'] and failure['reason']
                and type(failure['offset']) is int and failure['offset'] >= 0, path, failure)
        COUNTS['negative_files'] += 1
        COUNTS['bad_' + category] += 1


def main():
    require(asammdf.__version__ == '8.8.35', asammdf.__version__)
    logging.getLogger('asammdf').addHandler(OracleLog())
    os.chdir(ROOT)
    WORK.mkdir(exist_ok=True)
    subprocess.run(['moon', 'build', '--target', 'native', '--release', '--deny-warn'], check=True)
    for seed in range(84):
        path = WORK / f'read-{seed}.mf4'
        synthesize(path, seed)
        check_reader(path)
    for seed in range(8):
        path = WORK / f'unsorted-{seed}.mf4'
        interleave(path, seed)
        check_reader(path)
    for seed in range(24):
        check_writer(WORK / f'write-{seed}.mf4', seed)
    check_negatives()
    require(COUNTS['read_files'] >= 80 and COUNTS['write_files'] >= 20 and COUNTS['negative_files'] >= 40, COUNTS)
    for key in ('dt', 'hl', 'dl', 'dz_0', 'dz_1', 'invalid_flags', 'interleaved', *(f'cc_{kind}' for kind in KINDS)):
        require(COUNTS[key] > 0, 'coverage missing', key)
    print(json.dumps({'oracle': asammdf.__version__, **COUNTS}, sort_keys=True))


if __name__ == '__main__':
    main()
