"""Emit the portable golden-case matrix to stdout; run moon fmt after regeneration."""

import zlib


def case(label, call):
    print(f'test "{label}" {{ {call} }}')


def generate():
    source = bytes.fromhex('a5f1100f70d3e2fe91')
    for order in ('little', 'big'):
        for width in range(1, 65):
            shift = (5 * width + 1) % 8
            data = source[:(shift + width + 7) // 8]
            expected = (int.from_bytes(data, order) >> shift) & ((1 << width) - 1)
            case(f'{order} {width}-bit field +{shift}',
                 f'field_case({width}, {shift}, {str(order == "big").lower()}, {expected}UL)')
    trees = set()
    for index in range(64):
        period = index % 19 + 2
        size = (index + 2) * (31 if index < 17 else 239)
        data = bytes(pos % period for pos in range(size))
        strategy = zlib.Z_FIXED if index % 3 == 0 else zlib.Z_DEFAULT_STRATEGY
        stream = zlib.compressobj(1 + index % 9, strategy=strategy)
        packed = stream.compress(data) + stream.flush()
        tree = (packed[2] >> 1) & 3
        trees.add(tree)
        case(f'zlib btype {tree} period {period} size {size}',
             f'inflate_case({period}, {size}, "{packed.hex()}")')
    if not {1, 2}.issubset(trees):
        raise ValueError('missing tree coverage')
    for storage in ('Plain', 'Zlib', 'Transposed'):
        for dtype in range(6):
            for width in ([8, 16, 32, 64] if dtype < 4 else [32, 64]):
                for mode in ('raw', 'scaled'):
                    case(f'{storage} CN {dtype}/{width} {mode}',
                         f'column_case({storage}, {dtype}, {width}, {str(mode == "scaled").lower()})')
    for kind, expected in {
        0: [-1, 0, 2, 5], 1: [-1, 1, 5, 11], 2: [1, 0, 4, 25],
        4: [2, 2, 6, 10], 5: [2, 2, 2, 10], 6: [-7, 9, 9, -7],
        7: ['?', 'zero', 'two', '?'], 8: ['?', 'low', 'low', '?'],
        9: [-1, 0, 2, -1], 10: ['?', 'zero', 'two', '?'],
        11: ['A|B', '', 'B', 'A'],
    }.items():
        for number, result in zip((-1, 0, 2, 5), expected, strict=True):
            value = f'Text("{result}")' if isinstance(result, str) else f'Real({result}.0)'
            if kind == 0:
                value = f'Signed({result}L)'
            case(f'CC {kind} input {number}', f'conversion_case({kind}, {number}, {value})')


if __name__ == '__main__':
    generate()
