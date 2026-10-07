import json
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SOURCES = {
    "VCSL": ["Chordophones/Zithers/Grand Piano, Kawai/Sustains/"],
    "VSCO-2-CE": [
        "Strings/Violin Section/susVib/",
        "Strings/Cello Section/susvib/",
        "Strings/Violin Section/Pizz/",
        "Strings/Cello Section/pizzT/",
        "Percussion/Glock/",
        "VSCO 1 Percussion/varWood/Camo's Shaker/",
        "VSCO 1 Percussion/drums/bass/bdrum_muted_",
    ],
}


def files(repo: str, prefixes: list[str]) -> list[str]:
    url = f"https://api.github.com/repos/sgossner/{repo}/git/trees/HEAD?recursive=1"
    tree = json.load(urllib.request.urlopen(url))["tree"]
    return [item["path"] for item in tree if item["type"] == "blob" and item["path"].endswith(".wav") and any(item["path"].startswith(p) for p in prefixes)]


def download(root: Path, repo: str, path: str) -> None:
    target = root / repo / path
    if target.exists():
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    url = f"https://raw.githubusercontent.com/sgossner/{repo}/HEAD/" + urllib.parse.quote(path)
    urllib.request.urlretrieve(url, target)


def main() -> None:
    root = Path(sys.argv[1])
    jobs = [(repo, path) for repo, prefixes in SOURCES.items() for path in files(repo, prefixes)]
    with ThreadPoolExecutor(16) as pool:
        list(pool.map(lambda job: download(root, *job), jobs))
    print(f"{len(jobs)} samples in {root}")


if __name__ == "__main__":
    main()
