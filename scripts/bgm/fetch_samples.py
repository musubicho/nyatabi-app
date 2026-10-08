import os
import subprocess
import sys
from pathlib import Path

SOURCES = {
    "VCSL": ("sgossner/VCSL", [
        "/Idiophones/Struck Idiophones/Vibraphone/Soft Mallets/",
        "/Idiophones/Struck Idiophones/Claps/",
        "/Idiophones/Struck Idiophones/Shaker, Small/",
    ]),
    "sfz/jlearman.jRhodes3d": ("sfzinstruments/jlearman.jRhodes3d", ["/jRhodes3d-mono/", "/jRhodes3d-mono-no-xfade.sfz", "/LICENSE"]),
    "sfz/dsmolken.double-bass": ("sfzinstruments/dsmolken.double-bass", ["/pizz/*.wav", "/d_smolken_rubner_bass_pizz.sfz", "/LICENSE"]),
    "sfz/virtuosity_drums": ("sfzinstruments/virtuosity_drums", [
        "/Samples/mid/kick/", "/Samples/mid/snare/", "/Samples/mid/hh/",
        "/Programs/mappings/mid/kick_snoff_map.sfz", "/Programs/mappings/mid/snare_center_map.sfz",
        "/Programs/mappings/mid/snare_crossstick_map.sfz", "/Programs/mappings/mid/hh_closed_map.sfz", "/LICENSE",
    ]),
}


# Plain HTTP downloads from GitHub get cut off mid-file on large responses, so everything goes through sparse git checkouts.
def fetch(target: Path, repo: str, patterns: list[str]) -> None:
    if not (target / ".git").exists():
        target.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["git", "clone", "-q", "--depth", "1", "--filter=blob:none", "--sparse", f"https://github.com/{repo}.git", target],
                       check=True, env=os.environ | {"GIT_LFS_SKIP_SMUDGE": "1"})
    subprocess.run(["git", "sparse-checkout", "set", "--no-cone", *patterns], cwd=target, check=True)
    subprocess.run(["git", "lfs", "pull"], cwd=target, check=True)


def main() -> None:
    root = Path(sys.argv[1])
    for folder, (repo, patterns) in SOURCES.items():
        fetch(root / folder, repo, patterns)
    print(f"{len(SOURCES)} sample sources in {root}")


if __name__ == "__main__":
    main()
