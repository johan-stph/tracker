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
CASK = "Casks/tracker-desktop.rb"


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def api(path, *args):
    return json.loads(gh("api", f"repos/{REPO}{path}", *args))


def render(version, digest, template_name="tracker.rb.in"):
    if not (re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
            and re.fullmatch(r"[a-f0-9]{64}", digest)):
        raise ValueError("Invalid release metadata")
    template = Path(__file__).with_name(template_name).read_text()
    return (template.replace("@VERSION@", version)
            .replace("@SHA256@", digest))


def publish():
    tag = os.environ["GITHUB_REF_NAME"]
    version = tag.removeprefix("v")
    if os.environ["GITHUB_REPOSITORY"] != REPO or api("")["private"]:
        raise RuntimeError("Expected the public tracker repository")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("Expected a stable version tag")

    assets = {
        FORMULA: (f"tracker-{version}-aarch64-apple-darwin.tar.gz", "tracker.rb.in"),
        CASK: (f"tracker-desktop-{version}-aarch64-apple-darwin.zip", "tracker-desktop.rb.in"),
    }
    directory = Path("target/dist")
    tree = api("/git/trees/main?recursive=1")
    if tree.get("truncated"):
        raise RuntimeError("Incomplete tap tree")
    paths = {entry["path"] for entry in tree["tree"]}
    current = {}
    files = []
    for path, (name, _) in assets.items():
        doc = api(f"/contents/{path}?ref=main") if path in paths else {}
        old = base64.b64decode(doc.get("content", "")).decode()
        previous = re.search(r'^  version "([0-9.]+)"', old, re.M)
        if previous and tuple(map(int, previous[1].split("."))) > tuple(map(int, version.split("."))):
            raise RuntimeError("Refusing to downgrade the tap")
        current[path] = (old, doc.get("sha"))
        files.extend([name, name + ".sha256"])

    # A previous attempt may already have published the immutable release.
    # Never replace its binaries with a new build.
    exists = subprocess.run(["gh", "release", "view", tag, "-R", REPO],
                            stdout=subprocess.DEVNULL).returncode == 0
    if not exists:
        gh("release", "create", tag, *(str(directory / f) for f in files), "-R", REPO,
           "--verify-tag", "--title", f"Tracker {tag}", "--generate-notes")

    release = api(f"/releases/tags/{tag}")
    if release["draft"] or release["prerelease"]:
        raise RuntimeError("Expected a published stable release")
    updates = {}
    with tempfile.TemporaryDirectory() as tmp:
        patterns = [arg for f in files for arg in ("--pattern", f)]
        gh("release", "download", tag, "-R", REPO, "--dir", tmp, *patterns)
        for path, (name, template) in assets.items():
            digest = hashlib.sha256((Path(tmp) / name).read_bytes()).hexdigest()
            if (Path(tmp) / (name + ".sha256")).read_text().strip() != f"{digest}  {name}":
                raise RuntimeError(f"Published archive checksum mismatch for {name}")
            if not exists and hashlib.sha256((directory / name).read_bytes()).hexdigest() != digest:
                raise RuntimeError("Published archive differs from the tested build")
            text = render(version, digest, template)
            subprocess.run(["ruby", "-c"], input=text, text=True, check=True)
            if text != current[path][0]:
                updates[path] = text

    # Verify both packages before changing either entry. A retry skips completed writes.
    for path, text in updates.items():
        sha = current[path][1]
        compare = ["-f", f"sha={sha}"] if sha else []
        api(f"/contents/{path}", "--method", "PUT", "-f", "branch=main", *compare,
            "-f", f"message=brew: publish {tag} {path}",
            "-f", "content=" + base64.b64encode(text.encode()).decode())


if __name__ == "__main__":
    publish()
