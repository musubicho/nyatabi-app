import json
import pathlib
import sys

build = pathlib.Path(sys.argv[1])
repo = pathlib.Path(__file__).resolve().parent.parent
current = {}

for target in sys.argv[2:]:
    for path in (build / target).rglob('*.stringsdata'):
        if path.name in {'DebugViewController.stringsdata', 'ExtractedAppShortcutsMetadata.stringsdata'}:
            continue
        payload = json.loads(path.read_bytes())
        source = pathlib.Path(payload.get('source', ''))
        if not source.is_file() or not source.resolve().is_relative_to(repo):
            continue
        key = (target, source.resolve())
        previous = current.get(key)
        if previous is None or path.stat().st_mtime_ns > previous.stat().st_mtime_ns:
            current[key] = path

for path in sorted(current.values()):
    print(path)
