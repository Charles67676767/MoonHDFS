"""Download and verify the fixed Hadoop distribution, then prepare mountpoints."""
from pathlib import Path
import hashlib
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
SHA512 = "79a383e156022d6690da359120b25db8146452265d92a4e890d9ea78c2078a01b661daf78163ee9b4acef7106b01fd5c8d1a55f7ad284f88b31ab3f402ae3acf"
ARCHIVE = ROOT / "docker/hadoop-3.4.2.tar.gz"


def verified(path):
    digest = hashlib.sha512()
    with path.open("rb") as source:
        while chunk := source.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest() == SHA512


def main():
    (ROOT / "_build").mkdir(exist_ok=True)
    if ARCHIVE.is_symlink():
        raise SystemExit("Archive must not be a symlink")
    if ARCHIVE.is_file() and verified(ARCHIVE):
        print("Verified Hadoop 3.4.2 archive is ready")
        return
    partial = ARCHIVE.with_suffix(".gz.part")
    if partial.is_symlink():
        raise SystemExit("Partial archive must not be a symlink")
    for site in ["https://dlcdn.apache.org/hadoop", "https://archive.apache.org/dist/hadoop"]:
        url = site + "/common/hadoop-3.4.2/hadoop-3.4.2.tar.gz"
        try:
            print("Downloading", url, flush=True)
            with urllib.request.urlopen(url, timeout=60) as source, partial.open("wb") as out:
                while chunk := source.read(1024 * 1024):
                    out.write(chunk)
            if not verified(partial):
                raise ValueError("Hadoop SHA-512 mismatch")
            partial.replace(ARCHIVE)
            print("Verified Hadoop 3.4.2 archive is ready")
            return
        except Exception as error:
            partial.unlink(missing_ok=True)
            print(type(error).__name__ + ": " + str(error), flush=True)
    raise SystemExit("Unable to obtain the verified Hadoop distribution")


if __name__ == "__main__":
    main()
