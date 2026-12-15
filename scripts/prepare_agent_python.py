"""Prepare the pinned offline Python distribution used in the Android APK."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shutil
import time
from urllib.request import urlopen


VERSION = "0.27.7"
CDN = f"https://cdn.jsdelivr.net/pyodide/v{VERSION}/full/"
CORE = {
    "pyodide.mjs": "04c052c815abb0bf2981fa38c2dfa58e3120ee5288c956df2b2a15e301782c5f",
    "pyodide.asm.js": "6b4c90de5b7172873f04f21884d0e9d2274e305fe32116558fe3e4fbe3618d51",
    "pyodide.asm.wasm": "a50dd1843f805a0b7c45b61037ee0d7b26dfe85efe0e18ef95a34ad24e401f5f",
    "python_stdlib.zip": "16611534726e5d8ac2bd8f926410b2dcb8d6f49aa24913463533b457a2115c16",
    "pyodide-lock.json": "9c45b916001a750f4102fc287494f3eab215909c7535c626a20db80fd6333e2c",
}
LICENSES = {
    "LICENSE-pyodide.txt": (
        f"https://raw.githubusercontent.com/pyodide/pyodide/{VERSION}/LICENSE",
        "1f256ecad192880510e84ad60474eab7589218784b9a50bc7ceee34c2b91f1d5",
    ),
    "LICENSE-python.txt": (
        "https://raw.githubusercontent.com/python/cpython/v3.12.7/LICENSE",
        "3b2f81fe21d181c499c59a256c8e1968455d6689d269aa85373bfb6af41da3bf",
    ),
}


def matches(path, digest):
    return path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == digest


def prepare(directory, cache):
    directory.mkdir(parents=True, exist_ok=True)

    def install(entry):
        name, digest, url = entry
        if Path(name).name != name:
            raise ValueError(f"Unexpected Pyodide asset name: {name}")
        target = directory / name
        if matches(target, digest):
            return
        temporary = directory / (name + ".part")
        try:
            if cache is not None and matches(cache / name, digest):
                shutil.copyfile(cache / name, temporary)
            else:
                for attempt in range(3):
                    try:
                        with urlopen(url, timeout=30) as source:
                            with temporary.open("wb") as stream:
                                shutil.copyfileobj(source, stream)
                        break
                    except OSError:
                        if attempt == 2:
                            raise
                        time.sleep(attempt + 1)
            if not matches(temporary, digest):
                raise ValueError(f"SHA-256 mismatch: {name}")
            temporary.replace(target)
        finally:
            temporary.unlink(missing_ok=True)

    with ThreadPoolExecutor(max_workers=5) as pool:
        list(pool.map(install, ((name, digest, CDN + name) for name, digest in CORE.items())))
        lock = json.loads((directory / "pyodide-lock.json").read_text(encoding="utf-8"))
        packages = lock["packages"]
        wheels = {}

        def include(name):
            package = packages[name]
            filename = package["file_name"]
            if filename in wheels:
                return
            wheels[filename] = package["sha256"]
            for dependency in package["depends"]:
                include(dependency)

        for name in ("numpy", "pandas"):
            include(name)
        list(pool.map(install, ((name, digest, CDN + name) for name, digest in wheels.items())))
        list(pool.map(install, ((name, digest, url) for name, (url, digest) in LICENSES.items())))

    for existing in directory.iterdir():
        if existing.is_file() and existing.name not in CORE | wheels | LICENSES:
            existing.unlink()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cache", type=Path)
    args = parser.parse_args()
    prepare(args.out, args.cache)
