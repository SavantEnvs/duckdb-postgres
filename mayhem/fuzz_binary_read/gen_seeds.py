"""Generate the seed corpus: one valid PGCOPY file per schema of mayhem/fuzz_binary_read.cpp, each
prefixed with the schema-selector byte. Run: python3 mayhem/fuzz_binary_read/gen_seeds.py"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from pgcopy import *  # noqa: E402

num = lambda *a: numeric(*a)
seeds = {
    0: [[i32(42), b"hello"], [i32(-1), None]],
    1: [[num([123, 4500], 0, 0, 2)], [num([], 0, 0xC000, 0)], [num([1], -1, 0x4000, 4)]],
    2: [[num([12345, 6789, 1000], 1, 0, 6)]],
    3: [[num([12, 3000], 0, 0, 1), num([1, 2300], 0, 0x4000, 2)]],
    4: [[i64(0), i64(86400 * 10**6 * 365)], [i64(-10**15), None]],
    5: [[i32(7000), i64(3600 * 10**6), i64(0) + i32(0)]],
    6: [[array1d(20, [i64(1), i64(2), None])]],
    7: [[array1d(25, [b"a", b"bc", None])]],
    8: [[i16(2) + i32(23) + i32(4) + i32(5) + i32(25) + i32(2) + b"xy"]],
    9: [[i64(1000) + i32(3) + i32(1), bytes(range(16))]],
    10: [[b"\x01", i16(5), i64(9), struct.pack(">f", 1.5), f64(2.5)]],
    11: [[b"\x00\x01\x02", b"text"]],
    12: [[array1d(1700, [num([1, 5000], 0, 0, 2)])]],
    13: [[num([3, 1400], 0, 0, 2)]],
    14: [[b"a"]],
    15: [[array1d(1114, [i64(1)])]],
}
d = os.path.join(os.path.dirname(__file__), "testsuite")
os.makedirs(d, exist_ok=True)
for k, rows in seeds.items():
    open(os.path.join(d, "schema%02d.bin" % k), "wb").write(bytes([k]) + pgcopy(rows))
