"""Publish a tested tag, then pin the tap to the uploaded GitHub asset."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

REPO = "johan-stph/tracker"
FORMULA = "Formula/tracker.rb"


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def api(path, *args):
    return json.loads(gh("api", f"repos/{REPO}{path}", *args))


def render(version, asset_id, digest):
    if not (re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
            and type(asset_id) is int and asset_id > 0
            and re.fullmatch(r"[a-f0-9]{64}", digest)):
        raise ValueError("Invalid release metadata")
    template = Path(__file__).with_name("tracker.rb.in").read_text()
    return (template.replace("@VERSION@", version)
            .replace("@ASSET_ID@", str(asset_id)).replace("@SHA256@", digest))


def publish():
    tag = os.environ["GITHUB_REF_NAME"]
    version = tag.removeprefix("v")
    if os.environ["GITHUB_REPOSITORY"] != REPO or not api("")["private"]:
        raise RuntimeError("Expected the private tracker repository")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Expected a stable version tag")

    current = api(f"/contents/{FORMULA}?ref=main")
    old = base64.b64decode(current["content"]).decode()
    previous = re.search(r'^  version "([0-9.]+)"', old, re.M)
    if previous and tuple(map(int, previous[1].split("."))) > tuple(map(int, version.split("."))):
        raise RuntimeError("Refusing to downgrade the tap")

    name = f"tracker-{version}-aarch64-apple-darwin.tar.gz"
    archive = Path("target/dist") / name
    # A previous attempt may already have published the immutable release.
    # Never replace its binaries with a new build.
    exists = subprocess.run(["gh", "release", "view", tag, "-R", REPO],
                            stdout=subprocess.DEVNULL).returncode == 0
    if not exists:
        gh("release", "create", tag, str(archive), f"{archive}.sha256", "-R", REPO,
           "--verify-tag", "--title", f"Tracker {tag}", "--generate-notes")

    release = api(f"/releases/tags/{tag}")
    if release["draft"] or release["prerelease"]:
        raise RuntimeError("Expected a published stable release")
    asset = next(a for a in release["assets"] if a["name"] == name)
    with tempfile.TemporaryDirectory() as tmp:
        gh("release", "download", tag, "-R", REPO, "--dir", tmp,
           "--pattern", name, "--pattern", name + ".sha256")
        digest = hashlib.sha256((Path(tmp) / name).read_bytes()).hexdigest()
        if (Path(tmp) / (name + ".sha256")).read_text().strip() != f"{digest}  {name}":
            raise RuntimeError("Published archive checksum mismatch")
        if not exists and hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Published archive differs from the tested build")

    formula = render(version, asset["id"], digest)
    subprocess.run(["ruby", "-c"], input=formula, text=True, check=True)
    if formula == old:
        print("Tap is already current")
        return
    # Compare-and-swap on the file SHA preserves concurrent edits on main.
    api(f"/contents/{FORMULA}", "--method", "PUT", "-f", "branch=main",
        "-f", f"sha={current['sha']}", "-f", f"message=brew: publish {tag}",
        "-f", "content=" + base64.b64encode(formula.encode()).decode())


if __name__ == "__main__":
    publish()
