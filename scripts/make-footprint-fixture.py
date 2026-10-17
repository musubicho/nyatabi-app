import argparse
import datetime
import math


def point(index):
    latitude = 34.69 + 0.05 * math.sin(index / 500)
    longitude = 135.50 + 0.05 * math.cos(index / 700)
    at = datetime.datetime(2022, 1, 1) + datetime.timedelta(seconds=60 * index)
    return latitude, longitude, at.isoformat() + "Z"


def write_gpx(out, count):
    out.write('<?xml version="1.0"?><gpx version="1.1" creator="footprint-stress"><trk><trkseg>\n')
    for index in range(count):
        latitude, longitude, at = point(index)
        out.write(f'<trkpt lat="{latitude:.6f}" lon="{longitude:.6f}"><time>{at}</time></trkpt>\n')
    out.write("</trkseg></trk></gpx>\n")


def write_timeline(out, count, per_segment=60):
    out.write('{"semanticSegments":[')
    for segment in range(count // per_segment):
        first = segment * per_segment
        if segment:
            out.write(",")
        steps = ",".join(
            f'{{"point":"{point(i)[0]:.7f}°, {point(i)[1]:.7f}°","time":"{point(i)[2]}"}}'
            for i in range(first, first + per_segment)
        )
        out.write(f'{{"startTime":"{point(first)[2]}","endTime":"{point(first + per_segment - 1)[2]}","timelinePath":[{steps}]}}')
    out.write("]}")


def main():
    parser = argparse.ArgumentParser(description="Write a synthetic footprint import file: one point per minute from 2022-01-01 around Osaka.")
    parser.add_argument("format", choices=["gpx", "timeline"])
    parser.add_argument("output")
    parser.add_argument("--points", type=int, default=1_250_000, help="about 82 bytes per GPX point, 71 per Timeline point")
    args = parser.parse_args()
    with open(args.output, "w") as out:
        (write_gpx if args.format == "gpx" else write_timeline)(out, args.points)


if __name__ == "__main__":
    main()
