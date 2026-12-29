"""Tiny PGCOPY (PostgreSQL COPY ... BINARY) file writer, used by test.sh and to generate fuzz seeds."""
import struct

SIG = b"PGCOPY\n\xff\r\n\0"


def numeric(digits, weight, sign, dscale):
    return struct.pack(">hhHH", len(digits), weight, sign, dscale) + b"".join(struct.pack(">h", d) for d in digits)


def i16(v): return struct.pack(">h", v)
def i32(v): return struct.pack(">i", v)
def i64(v): return struct.pack(">q", v)
def f64(v): return struct.pack(">d", v)


def pgcopy(rows):
    """rows: list of rows, each a list of bytes (field payload) or None (NULL)."""
    out = SIG + i32(0) + i32(0)
    for row in rows:
        out += i16(len(row))
        for f in row:
            out += i32(-1) if f is None else i32(len(f)) + f
    return out + i16(-1)


def array1d(elem_oid, elems):
    out = i32(1) + i32(0) + i32(elem_oid) + i32(len(elems)) + i32(1)
    for e in elems:
        out += i32(-1) if e is None else i32(len(e)) + e
    return out
