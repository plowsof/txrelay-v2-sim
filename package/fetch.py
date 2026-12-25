#!/usr/bin/env python3
"""Download the prebuilt test files from GitHub and unpack them, without Docker.   usage: fetch.py [TAG or sha256:DIGEST]

Run as root on Ubuntu 22.04. Writes /root/.monerosim, /root/monerosim and /root/ready. Every file is checked against its sha256.
"""
import hashlib, json, subprocess, sys, tempfile, urllib.request as u
REPO = "plowsof/txrelay-v2-sim"
ref = sys.argv[1] if len(sys.argv) > 1 else "latest"
token = json.load(u.urlopen(f"https://ghcr.io/token?scope=repository:{REPO}:pull"))["token"]
def get(path):
    r = u.Request(f"https://ghcr.io/v2/{REPO}/{path}", headers={"Accept": "application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json"})
    r.add_unredirected_header("Authorization", "Bearer " + token)
    return u.urlopen(r)
raw = get(f"manifests/{ref}").read(); digest = "sha256:" + hashlib.sha256(raw).hexdigest()
if ref.startswith("sha256:") and ref != digest: sys.exit("the package does not match the digest you asked for")
print("package", digest)
for layer in json.loads(raw)["layers"]:
    with tempfile.NamedTemporaryFile(dir="/root") as f:
        h, r = hashlib.sha256(), get("blobs/" + layer["digest"])
        while b := r.read(1 << 20): h.update(b); f.write(b)
        f.flush()
        if "sha256:" + h.hexdigest() != layer["digest"]: sys.exit("a download is damaged")
        subprocess.run(["tar", "-C", "/", "--no-same-owner", "--no-overwrite-dir", "-xf", f.name], check=True)
print("unpacked")
