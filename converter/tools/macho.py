"""Changes to arm64 program files that Apple's tools can't make, or that have to work without a Mac."""
import hashlib
import struct
from pathlib import Path


def align_string_pool(path):
    """Align LC_SYMTAB strings using trailing padding before the code signature.

    Return whether the file changed. Refuse layouts requiring other data to move.
    The caller must sign the modified binary again.
    """
    path = Path(path)
    data = bytearray(path.read_bytes())
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("expected a thin little-endian Mach-O 64 binary")
    ncmds, sizeofcmds = struct.unpack_from("<II", data, 16)
    end = 32 + sizeofcmds
    if end > len(data):
        raise ValueError("truncated Mach-O load commands")
    symtab = signature = linkedit = None
    offset = 32
    for _ in range(ncmds):
        if offset + 8 > end:
            raise ValueError("truncated Mach-O load command")
        cmd, size = struct.unpack_from("<II", data, offset)
        minimum = {2: 24, 0x1d: 16, 0x19: 72}.get(cmd, 8)
        if size < minimum or offset + size > end:
            raise ValueError("invalid Mach-O load command size")
        if cmd == 2:  # LC_SYMTAB
            symtab = offset
        elif cmd == 0x1d:  # LC_CODE_SIGNATURE
            signature = struct.unpack_from("<I", data, offset + 8)[0]
        elif cmd == 0x19 and data[offset + 8:offset + 24].rstrip(b"\0") == b"__LINKEDIT":
            linkedit = struct.unpack_from("<QQ", data, offset + 40)
        offset += size
    if symtab is None:
        return False
    stroff, strsize = struct.unpack_from("<II", data, symtab + 16)
    padding = -stroff % 8
    if not strsize or not padding:
        return False
    pool_end = stroff + strsize
    boundary = signature if signature is not None else len(data)
    # Only consume the alignment padding at the end of LINKEDIT's string pool.
    if (linkedit is None or stroff < max(end, linkedit[0])
            or boundary > min(len(data), sum(linkedit))
            or boundary != (pool_end + 7) // 8 * 8
            or pool_end + padding > boundary
            or any(data[pool_end:boundary])):
        raise ValueError(f"cannot align string pool using trailing padding: {path.name}")
    data[stroff + padding:pool_end + padding] = data[stroff:pool_end]
    data[stroff:stroff + padding] = bytes(padding)
    struct.pack_into("<I", data, symtab + 16, stroff + padding)
    path.write_bytes(data)
    return True


def find_variable(path, where, code=False):
    """Offset of a variable from the start of the program: by symbol, or by address for 8 bytes nothing else uses.
    With code=True, that of a function, only by symbol.

    An address has to lie between the last variable of a writable segment and the segment's end. That space is there
    because segments end on a page boundary; it holds zeros, and no part of the program refers to it.
    """
    data = Path(path).read_bytes()
    offset, base, segments, symtab = 32, None, [], None
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == 0x19:
            name = data[offset + 8:offset + 24].rstrip(b"\0")
            addr, length = struct.unpack_from("<QQ", data, offset + 24)
            prot, count = struct.unpack_from("<iI", data, offset + 60)
            ends = [sum(struct.unpack_from("<QQ", data, offset + 72 + 80 * i + 32)) for i in range(count)]
            if name == b"__TEXT":
                base, text = addr, (addr, addr + length)
            if prot & 2 and ends:
                segments.append((addr, max(ends), addr + length))
        elif cmd == 2:
            symtab = struct.unpack_from("<4I", data, offset + 8)
        offset += size
    if base is None or symtab is None:
        raise ValueError(f"no program or symbol table: {Path(path).name}")
    if isinstance(where, str):
        symoff, nsyms, stroff, _ = symtab
        found = {value for strx, kind, _, _, value in (struct.unpack_from("<IBBHQ", data, symoff + 16 * i) for i in range(nsyms))
                 if not kind & 0xe0 and kind & 0x0e == 0x0e and data.startswith(where.encode() + b"\0", stroff + strx)}
        if len(found) != 1:
            raise ValueError(f"{where} is in {Path(path).name} {len(found)} times, expected once")
        address = found.pop()
        if code and not text[0] <= address < text[1]:
            raise ValueError(f"{where} isn't a function")
        if not code and not any(start <= address < end for start, end, _ in segments):
            raise ValueError(f"{where} isn't a variable")
    elif not any(end <= where and where + 8 <= last for _, end, last in segments) or where % 8:
        raise ValueError(f"{where:#x} isn't free space after the variables of {Path(path).name}")
    else:
        address = where
    return address - base


def patch_instruction(path, symbol, old, new):
    """Replace one instruction, or a few in a row, inside one function of a thin arm64 binary.

    old and new are instruction words as integers, or equally long lists of them. Raises ValueError unless the function
    exists and contains old exactly once, so a different build of the app is never half-patched.
    Returns the address changed. The caller must sign the modified binary again.
    """
    old, new = ([w] if isinstance(w, int) else list(w) for w in (old, new))
    if not old or len(old) != len(new):
        raise ValueError("a patch must replace instructions with the same number of them")
    want = struct.pack(f"<{len(old)}I", *old)
    path = Path(path)
    data = bytearray(path.read_bytes())
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe":
        raise ValueError("expected a thin little-endian Mach-O 64 binary")
    offset, sections, symtab = 32, [], None
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == 0x19:  # LC_SEGMENT_64: its sections follow, 80 bytes each
            for i in range(struct.unpack_from("<I", data, offset + 64)[0]):
                sections.append(struct.unpack_from("<QQI", data, offset + 72 + 80 * i + 32))
        elif cmd == 2:  # LC_SYMTAB
            symtab = struct.unpack_from("<4I", data, offset + 8)
        offset += size
    if symtab is None:
        raise ValueError(f"no symbol table: {path.name}")
    symoff, nsyms, stroff, _ = symtab
    name, start, starts = symbol.encode() + b"\0", None, set()
    for i in range(nsyms):
        strx, kind, sect, _, value = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
        if kind & 0xe0 or kind & 0x0e != 0x0e:  # debugging entry, or not defined in a section
            continue
        starts.add(value)
        if data.startswith(name, stroff + strx):
            start, section = value, sections[sect - 1]
    if start is None:
        raise ValueError(f"{symbol} isn't in {path.name}")
    addr, length, fileoff = section
    end = min([v for v in starts if v > start] + [addr + length])
    hits = [a for a in range(start, end - len(want) + 1, 4) if data.startswith(want, a - addr + fileoff)]
    if len(hits) != 1:
        raise ValueError(f"{symbol}: found {' '.join(f'{w:#010x}' for w in old)} {len(hits)} times, expected once")
    struct.pack_into(f"<{len(new)}I", data, hits[0] - addr + fileoff, *new)
    path.write_bytes(data)
    return hits[0]


def as_library(path):
    """Let another app dlopen() a thin arm64 program: mark it as a bundle and shrink its 4 GB __PAGEZERO.

    The program's code doesn't move. LC_MAIN stays, so whoever loads it can find where to start.
    The caller must sign the modified binary again.
    """
    path = Path(path)
    data = bytearray(path.read_bytes())
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", data, 12)[0] != 2:
        raise ValueError(f"expected a thin arm64 program: {path.name}")
    offset, first, zero = 32, None, None
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == 0x19:  # LC_SEGMENT_64
            if data[offset + 8:offset + 24].rstrip(b"\0") == b"__PAGEZERO":
                zero = offset
            elif first is None:
                first = struct.unpack_from("<Q", data, offset + 24)[0]
        offset += size
    if zero is None or first is None or first < 0x4000:
        raise ValueError(f"unexpected memory layout: {path.name}")
    struct.pack_into("<QQ", data, zero + 24, first - 0x4000, 0x4000)  # address, size: one page, right before the code
    flags = struct.unpack_from("<I", data, 24)[0]
    struct.pack_into("<I", data, 12, 8)                    # MH_EXECUTE -> MH_BUNDLE
    struct.pack_into("<I", data, 24, flags & ~0x200000)    # MH_PIE is for programs only
    path.write_bytes(data)


def _commands(data):
    """The load commands of a thin arm64 binary as separate pieces that can be changed and put back with _put()."""
    if len(data) < 32 or data[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", data, 4)[0] != 0x100000c:
        raise ValueError("expected a thin arm64 binary")
    count, size = struct.unpack_from("<II", data, 16)
    commands, offset, end = [], 32, 32 + size
    for _ in range(count):
        length = struct.unpack_from("<I", data, offset + 4)[0] if offset + 8 <= min(end, len(data)) else 0
        if length < 8 or length % 8 or offset + length > min(end, len(data)):
            raise ValueError("invalid load commands")
        commands.append(bytearray(data[offset:offset + length]))
        offset += length
    if offset != end:
        raise ValueError("invalid load commands")
    return commands


def _kind(command):
    return struct.unpack_from("<I", command)[0]


def _segment(commands, name):
    return next((c for c in commands if _kind(c) == 0x19 and c[8:24].rstrip(b"\0") == name), None)


def _put(data, commands):
    """Writes the commands back, if they still fit in front of the code."""
    first = min((o for c in commands if _kind(c) == 0x19 for i in range(struct.unpack_from("<I", c, 64)[0])
                 for o in [struct.unpack_from("<I", c, 72 + 80 * i + 48)[0]] if o), default=len(data))
    new, before = b"".join(commands), 32 + struct.unpack_from("<I", data, 20)[0]
    if max(32 + len(new), before) > first:
        raise ValueError("no room for the changed load commands")
    data[32:max(32 + len(new), before)] = new.ljust(before - 32, b"\0")
    struct.pack_into("<II", data, 16, len(commands), len(new))


def _named(kind, head, name):
    """A load command that ends in a name. `head` is what comes between its size and the name."""
    name = name.encode() + b"\0"
    size = (8 + len(head) + len(name) + 7) // 8 * 8
    return bytearray((struct.pack("<II", kind, size) + head + name).ljust(size, b"\0"))


def retarget(path, minos, sdk, libraries, rpath="@executable_path/Frameworks"):
    """Turn a Mac program file into an unsigned iOS one: arm64 only, marked for iOS, `libraries` renamed, `rpath` added.

    Does what lipo, vtool and install_name_tool do for convert_app.py. Raises ValueError unless every library is found.
    """
    path = Path(path)
    data = bytearray(path.read_bytes())
    if data[:4] == b"\xca\xfe\xba\xbe":  # several kinds of Mac in one file
        parts = [struct.unpack_from(">5I", data, 8 + 20 * i) for i in range(struct.unpack_from(">I", data, 4)[0])]
        part = next(((offset, size) for cpu, _, offset, size, _ in parts if cpu == 0x100000c), None)
        if part is None or sum(part) > len(data):
            raise ValueError(f"no arm64 part: {path.name}")
        data = data[part[0]:sum(part)]
    commands, left, result, marked, paths = _commands(data), dict(libraries), [], False, set()
    names = _segment(commands, b"__LINKEDIT")
    for c in commands:
        kind = _kind(c)
        if kind == 0x1d:  # LC_CODE_SIGNATURE: the Mac signature is at the very end and can't stay valid
            offset, size = struct.unpack_from("<II", c, 8)
            start = struct.unpack_from("<Q", names, 40)[0] if names else len(data)
            if offset + size != len(data) or offset < start:
                raise ValueError(f"unexpected place for the signature: {path.name}")
            del data[offset:]
            struct.pack_into("<Q", names, 48, offset - start)
            continue
        if kind == 0x32:  # LC_BUILD_VERSION
            c, marked = bytearray(struct.pack("<6I", kind, 24, 2, minos, sdk, 0)), True
        elif kind in (0xc, 0x80000018):  # LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB
            name = bytes(c[struct.unpack_from("<I", c, 8)[0]:]).split(b"\0")[0].decode()
            if name in libraries:
                c = _named(kind, struct.pack("<I", 24) + c[12:24], libraries[name])
                left.pop(name, None)
        elif kind == 0x8000001c:  # LC_RPATH
            paths.add(bytes(c[struct.unpack_from("<I", c, 8)[0]:]).split(b"\0")[0].decode())
        result.append(c)
    if left or not marked:
        raise ValueError(f"{path.name} doesn't link {', '.join(left)}" if left else f"not marked for the Mac: {path.name}")
    if rpath not in paths:
        result.append(_named(0x8000001c, struct.pack("<I", 12), rpath))
    _put(data, result)
    path.write_bytes(data)


def sign_ad_hoc(path, identifier, program=False):
    """Give an unsigned arm64 file a signature that vouches for nobody, as `codesign -s -` does.

    iOS doesn't accept it. It gives the tool that signs the app for real a complete file to start from.
    """
    page = 0x4000
    path = Path(path)
    data = bytearray(path.read_bytes())
    commands, end = _commands(data), len(data)
    names, text = _segment(commands, b"__LINKEDIT"), _segment(commands, b"__TEXT")
    if names is None or text is None or any(_kind(c) == 0x1d for c in commands):
        raise ValueError(f"can't sign {path.name}")
    start, size = struct.unpack_from("<QQ", names, 40)
    if start + size != end:
        raise ValueError(f"unexpected layout: {path.name}")
    data += bytes(-end % 16)
    end = len(data)
    name, pages = identifier.encode() + b"\0", (end + page - 1) // page
    hashes = 88 + len(name) + 2 * 32
    length = hashes + 32 * pages
    room = (12 + 3 * 8 + length + 12 + 8 + 15) // 16 * 16
    struct.pack_into("<Q", names, 48, end + room - start)
    struct.pack_into("<Q", names, 32, max(struct.unpack_from("<Q", names, 32)[0], (end + room - start + 0x3fff) // 0x4000 * 0x4000))
    _put(data, commands + [struct.pack("<4I", 0x1d, 16, end, room)])
    requirements = struct.pack(">3I", 0xfade0c01, 12, 0)
    # The code directory: Apple's cs_blobs.h. Two special hashes (no Info.plist), then one for every page.
    directory = struct.pack(">9I4B4I4Q", 0xfade0c02, length, 0x20400, 2, hashes, 88, 2, pages, end, 32, 2, 0, 14,
                            0, 0, 0, 0, 0, *struct.unpack_from("<QQ", text, 40), int(program))
    directory += name + hashlib.sha256(requirements).digest() + bytes(32)
    directory += b"".join(hashlib.sha256(data[i:min(i + page, end)]).digest() for i in range(0, end, page))
    parts, at = [(0, directory), (2, requirements), (0x10000, struct.pack(">2I", 0xfade0b01, 8))], 12 + 3 * 8
    index = b""
    for slot, blob in parts:
        index += struct.pack(">2I", slot, at)
        at += len(blob)
    data += (struct.pack(">3I", 0xfade0cc0, at, 3) + index + b"".join(blob for _, blob in parts)).ljust(room, b"\0")
    path.write_bytes(data)
