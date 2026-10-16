#!/usr/bin/env python3
"""Pack Natural Earth 10m layers into the share card base maps.

Usage: scripts/pack-naturalearth.py <dir with ne_10m_*.geojson> <output dir>

Source: https://github.com/nvkelso/natural-earth-vector (public domain).
Country borders are left out on purpose: mainland China requires approved maps for borders and province lines.

naturalearth-10m.bin, little endian: b"NEB2", then records of
u8 layer (0 land ring, 1 lake ring, 2 river), u32 count,
f32 minLon minLat maxLon maxLat, count x (f32 lon, f32 lat).

regions-<cc>.bin: b"NER1", u32 region count, then per region
text id, u8 name count, (text language, text name) x count, u32 ring count,
per ring u32 count, count x (f32 lon, f32 lat). text = u16 length + UTF-8.
"""
import json
import os
import struct
import sys

TOLERANCE = 0.008
REGION_TOLERANCE = 0.004
LAYERS = [
    ("ne_10m_land.geojson", 0),
    ("ne_10m_lakes.geojson", 1),
    ("ne_10m_rivers_lake_centerlines.geojson", 2),
]
REGION_COUNTRIES = {"JPN": "jp"}
REGION_NAMES = {"en": "name", "ja": "name_ja", "zh-Hans": "name_zh"}


def simplify(points, tolerance):
    if len(points) < 3:
        return points
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    stack = [(0, len(points) - 1)]
    while stack:
        start, end = stack.pop()
        ax, ay = points[start]
        bx, by = points[end]
        dx, dy = bx - ax, by - ay
        length = (dx * dx + dy * dy) ** 0.5
        best, index = 0.0, -1
        for i in range(start + 1, end):
            px, py = points[i]
            if length == 0:
                distance = ((px - ax) ** 2 + (py - ay) ** 2) ** 0.5
            else:
                distance = abs(dy * px - dx * py + bx * ay - by * ax) / length
            if distance > best:
                best, index = distance, i
        if best > tolerance and index > 0:
            keep[index] = True
            stack.append((start, index))
            stack.append((index, end))
    return [p for p, k in zip(points, keep) if k]


def lines(geometry):
    kind, coordinates = geometry["type"], geometry["coordinates"]
    if kind == "LineString":
        return [coordinates]
    if kind in ("MultiLineString", "Polygon"):
        return coordinates
    if kind == "MultiPolygon":
        return [ring for polygon in coordinates for ring in polygon]
    return []


def text(value):
    encoded = value.encode("utf-8")
    return struct.pack("<H", len(encoded)) + encoded


def pack_map(source, output):
    records = bytearray(b"NEB2")
    for name, layer in LAYERS:
        with open(os.path.join(source, name), encoding="utf-8") as handle:
            features = json.load(handle)["features"]
        kept = 0
        for feature in features:
            if feature.get("geometry") is None:
                continue
            for line in lines(feature["geometry"]):
                points = simplify([(float(p[0]), float(p[1])) for p in line], TOLERANCE)
                if len(points) < 2:
                    continue
                xs, ys = [p[0] for p in points], [p[1] for p in points]
                records += struct.pack("<BI4f", layer, len(points), min(xs), min(ys), max(xs), max(ys))
                for x, y in points:
                    records += struct.pack("<2f", x, y)
                kept += len(points)
        print(f"{name}: {kept} points")
    with open(output, "wb") as handle:
        handle.write(records)
    print(f"{output}: {len(records)} bytes")


def pack_regions(source, output_dir):
    with open(os.path.join(source, "ne_10m_admin_1_states_provinces.geojson"), encoding="utf-8") as handle:
        features = json.load(handle)["features"]
    for country, suffix in REGION_COUNTRIES.items():
        regions = [f for f in features if f["properties"].get("adm0_a3") == country and f.get("geometry")]
        body = bytearray(b"NER1") + struct.pack("<I", len(regions))
        for feature in regions:
            props = feature["properties"]
            names = [(language, props.get(field)) for language, field in REGION_NAMES.items() if props.get(field)]
            body += text(props.get("iso_3166_2") or props["adm1_code"]) + struct.pack("<B", len(names))
            for language, name in names:
                body += text(language) + text(name)
            rings = [simplify([(float(p[0]), float(p[1])) for p in ring], REGION_TOLERANCE) for ring in lines(feature["geometry"])]
            rings = [ring for ring in rings if len(ring) > 2]
            body += struct.pack("<I", len(rings))
            for ring in rings:
                body += struct.pack("<I", len(ring))
                for x, y in ring:
                    body += struct.pack("<2f", x, y)
        path = os.path.join(output_dir, f"regions-{suffix}.bin")
        with open(path, "wb") as handle:
            handle.write(body)
        print(f"{path}: {len(regions)} regions, {len(body)} bytes")


if __name__ == "__main__":
    os.makedirs(sys.argv[2], exist_ok=True)
    pack_map(sys.argv[1], os.path.join(sys.argv[2], "naturalearth-10m.bin"))
    pack_regions(sys.argv[1], sys.argv[2])
