"""Makes assets/world/outline.bin: the land, lakes and borders the command
centre's globe is drawn from.

    python tool/world_outline.py regions/sarnia.pmtiles

Any map file will do: each has the tile of the whole world in it (zoom 0),
and the shapes in that are just right for a globe. They come from
OpenStreetMap and Natural Earth, as the map itself does, under the same
credit.

The file, little-endian: "HFW1", then for land, lakes and borders in turn the
number of lines (uint16), the number of points in each (uint16), and all the
points as int16 pairs, longitude and latitude in hundredths of a degree.
"""

import gzip
import math
import struct
import sys
from pathlib import Path

EXTENT = 4096


def varint(data, i):
    shift = value = 0
    while True:
        byte = data[i]
        i += 1
        value |= (byte & 0x7F) << shift
        if byte < 0x80:
            return value, i
        shift += 7


def varints(data):
    i = 0
    while i < len(data):
        value, i = varint(data, i)
        yield value


def fields(data):
    """The fields of a protocol buffer message: (number, value)."""
    i = 0
    while i < len(data):
        key, i = varint(data, i)
        wire = key & 7
        if wire == 0:
            value, i = varint(data, i)
        else:
            size = {1: 8, 5: 4}.get(wire)
            if wire == 2:
                size, i = varint(data, i)
            value = data[i : i + size]
            i += size
        yield key >> 3, value


def unpack(data, how):
    return gzip.decompress(data) if how == 2 else data


def directory(data):
    """A PMTiles directory: (tile id, run length, length, offset)."""
    numbers = varints(data)
    count = next(numbers)
    ids, last = [], 0
    for _ in range(count):
        last += next(numbers)
        ids.append(last)
    runs = [next(numbers) for _ in range(count)]
    lengths = [next(numbers) for _ in range(count)]
    offsets = []
    for k in range(count):
        value = next(numbers)
        offsets.append(offsets[-1] + lengths[k - 1] if value == 0 and k else value - 1)
    return list(zip(ids, runs, lengths, offsets))


def world_tile(path):
    with open(path, "rb") as f:
        header = f.read(127)
        if header[:7] != b"PMTiles":
            sys.exit(f"{path} is not a PMTiles map")
        root_at, root_size, _, _, leaf_at, _, data_at, _ = struct.unpack("<8Q", header[8:72])
        inside, outside = header[97], header[98]
        f.seek(root_at)
        entries = directory(unpack(f.read(root_size), inside))
        while entries[0][1] == 0:  # the first entry points to more of the directory
            f.seek(leaf_at + entries[0][3])
            entries = directory(unpack(f.read(entries[0][2]), inside))
        if entries[0][0] != 0:
            sys.exit(f"{path} has no tile of the whole world")
        f.seek(data_at + entries[0][3])
        return unpack(f.read(entries[0][2]), outside)


def shapes(tile, wanted):
    """Each feature of the [wanted] layer: (properties, lists of points)."""
    for number, layer in fields(tile):
        if number != 3:
            continue
        name, keys, values, features = None, [], [], []
        for n, v in fields(layer):
            if n == 1:
                name = v.decode()
            elif n == 2:
                features.append(v)
            elif n == 3:
                keys.append(v.decode())
            elif n == 4:
                values.append(next((x.decode() if t == 1 else x for t, x in fields(v)), None))
        if name != wanted:
            continue
        for feature in features:
            tags, commands = [], []
            for n, v in fields(feature):
                if n == 2:
                    tags = list(varints(v))
                elif n == 4:
                    commands = list(varints(v))
            lines, x, y, i = [], 0, 0, 0
            while i < len(commands):
                what, times = commands[i] & 7, commands[i] >> 3
                i += 1
                if what == 7:  # close the ring
                    continue
                for _ in range(times):
                    dx, dy = commands[i], commands[i + 1]
                    i += 2
                    x += (dx >> 1) ^ -(dx & 1)
                    y += (dy >> 1) ^ -(dy & 1)
                    if what == 1:
                        lines.append([])
                    lines[-1].append((x, y))
            yield {keys[a]: values[b] for a, b in zip(tags[::2], tags[1::2])}, lines


def signed_area(ring):
    return sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring[-1:] + ring, ring)) / 2


def place(point):
    """Tile coordinates as longitude and latitude."""
    x = min(max(point[0] / EXTENT, 0), 1)
    y = min(max(point[1] / EXTENT, 0), 1)
    lat = math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y))))
    # The tile ends at 85 degrees. All there is beyond it in the south is
    # more Antarctica: its two bottom corners go to the pole.
    corner = lat < -84.9 and x in (0, 1)
    return round(x * 360 - 180, 2), -90.0 if corner else round(lat, 2)


def tidy(points):
    """[points] as places, without one twice in a row."""
    line = []
    for p in map(place, points):
        if not line or p != line[-1]:
            line.append(p)
    return line


def main():
    tile = world_tile(sys.argv[1])
    land, lakes, borders = [], [], []
    for _, rings in shapes(tile, "earth"):
        for ring in rings:
            # Specks and slivers would be a dirty mark on a globe.
            if len(ring) > 3 and abs(signed_area(ring)) > 12:
                (land if signed_area(ring) > 0 else lakes).append(tidy(ring))
    for properties, lines in shapes(tile, "boundaries"):
        if properties.get("kind") == "country":
            borders += [line for line in map(tidy, lines) if len(line) > 1]

    out = bytearray(b"HFW1")
    for group in (land, lakes, borders):
        out += struct.pack("<H", len(group))
        out += struct.pack(f"<{len(group)}H", *map(len, group))
        for line in group:
            for lon, lat in line:
                out += struct.pack("<2h", round(lon * 100), round(lat * 100))
    target = Path(__file__).parent.parent / "assets" / "world" / "outline.bin"
    target.parent.mkdir(exist_ok=True)
    target.write_bytes(out)
    print(f"{target}: {len(land)} pieces of land, {len(lakes)} lakes, {len(borders)} borders, {len(out):,} bytes")


if __name__ == "__main__":
    main()
