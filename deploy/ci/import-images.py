#!/usr/bin/python3 -I
"""Worker only. Read a gzipped docker save stream and import one Potok release."""

import fcntl
import gzip
import hashlib
import io
import json
import os
import re
import signal
import subprocess
import sys
import tarfile
import tempfile
import zlib

MIB = 1024 * 1024
MAX_WIRE, MAX_TAR, MAX_LAYERS = 128 * MIB, 256 * MIB, 384 * MIB
TAG = re.compile(r"[a-f0-9]{40}-[0-9]{1,14}-[0-9]{1,5}")


class Rejected(ValueError):
    pass


def require(condition, reason):
    if not condition:
        raise Rejected(reason)


def copy_limited(source, target, budget, digest=None):
    while chunk := source.read(min(65536, budget + 1)):
        budget -= len(chunk)
        require(budget >= 0, "image size limit exceeded")
        if digest is not None:
            digest.update(chunk)
        target.write(chunk)
    return budget


class DockerHeader(tarfile.TarInfo):
    # Refuse links, sparse entries and extended headers before tarfile reads their payload.
    def _proc_member(self, archive):
        require(self.type in (tarfile.REGTYPE, tarfile.AREGTYPE, tarfile.DIRTYPE)
                and 0 <= self.size <= MAX_TAR, "unsupported tar entry")
        require(re.fullmatch(r"[A-Za-z0-9._/-]+", self.name)
                and not {"", ".", ".."}.intersection(self.name.split("/")), "unsafe tar path")
        return super()._proc_member(archive)


def unique_keys(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "duplicate JSON key")
    return obj


def validate_index(index, names, tag):
    # Docker's OCI ref annotation may contain only the tag.
    descriptors = index["manifests"]
    require(isinstance(descriptors, list) and len(descriptors) == 2, "unexpected OCI index")
    for desc in [index, *descriptors]:
        annotations = desc.get("annotations", {})
        for key in ("io.containerd.image.name", "org.opencontainers.image.ref.name"):
            if key in annotations:
                ref = annotations[key]
                require(ref in names or (key.endswith("ref.name") and ref == tag),
                        "unexpected OCI image name")


def sanitize(source, target, names, tag):
    entries = {}
    for item in source:
        require(len(entries) < 512 and item.name not in entries, "duplicate or excess tar entries")
        entries[item.name] = item

    def member(path):
        require(path in entries and entries[path].isfile(), "missing image data")
        return entries[path]

    def metadata(path):
        item = member(path)
        require(item.size <= MIB, "oversized JSON")
        return json.load(source.extractfile(item), object_pairs_hook=unique_keys)

    def add(path, stream, size):
        item = tarfile.TarInfo(path)
        item.size = size
        target.addfile(item, stream)
        return path

    manifest = metadata("manifest.json")
    require(isinstance(manifest, list) and len(manifest) == 2, "expected two images")
    if "index.json" in entries:
        validate_index(metadata("index.json"), names, tag)

    # Only generated names and a new Docker manifest reach ctr. Never forward OCI
    # layout, repositories, archive headers or extra fields from the sender.
    remaining = names.copy()
    budget = MAX_LAYERS
    clean = []
    for i, image in enumerate(manifest):
        tags = image["RepoTags"]
        require(isinstance(tags, list) and len(tags) == 1 and tags[0] in remaining,
                "unexpected or repeated Docker tag")
        remaining.remove(tags[0])
        config = metadata(image["Config"])
        require(config["os"] == "linux" and config["architecture"] == "amd64",
                "expected linux/amd64")
        rootfs, layers = config["rootfs"], image["Layers"]
        require(rootfs["type"] == "layers" and isinstance(layers, list)
                and 1 <= len(layers) <= 64 and len(layers) == len(rootfs["diff_ids"]),
                "invalid layers")
        cfg = member(image["Config"])
        cfg_path = add(f"config-{i}.json", source.extractfile(cfg), cfg.size)
        paths = []
        for j, (path, diff_id) in enumerate(zip(layers, rootfs["diff_ids"])):
            raw = source.extractfile(member(path))
            stream = gzip.GzipFile(fileobj=raw) if raw.peek(2)[:2] == b"\x1f\x8b" else raw
            # Normalize Docker's plain and gzip layers to uncompressed tar streams.
            with tempfile.TemporaryFile(dir="/tmp") as layer:
                digest = hashlib.sha256()
                budget = copy_limited(stream, layer, budget, digest)
                require("sha256:" + digest.hexdigest() == diff_id, "layer digest mismatch")
                size = layer.tell()
                layer.seek(0)
                header = layer.read(512)
                if header != bytes(512):
                    tarfile.TarInfo.frombuf(header, "utf-8", "surrogateescape")
                layer.seek(0)
                paths.append(add(f"layer-{i}-{j}.tar", layer, size))
        clean.append({"Config": cfg_path, "RepoTags": tags, "Layers": paths})
    data = json.dumps(clean).encode()
    add("manifest.json", io.BytesIO(data), len(data))


def ctr(*args, stdin=subprocess.DEVNULL):
    return subprocess.run(
        ["/usr/local/bin/k3s", "ctr", "-n", "k8s.io", "images", *args],
        env={"PATH": "/usr/local/bin:/usr/bin:/bin", "HOME": "/root"},
        stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=120,
    ).stdout


def receive(args, stream):
    require(len(args) == 1 and TAG.fullmatch(args[0]), "invalid release tag")
    tag = args[0]
    names = {f"localhost/potok-{app}:{tag}" for app in ("backend", "frontend")}
    refs = {name.encode() for name in names}
    # The installed script is root-owned. Serialize the existence check and import.
    with open(__file__, "rb") as lock, tempfile.TemporaryFile(dir="/tmp") as clean:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with tempfile.TemporaryFile(dir="/tmp") as wire, tempfile.TemporaryFile(dir="/tmp") as archive:
            copy_limited(stream, wire, MAX_WIRE)
            wire.seek(0)
            with gzip.GzipFile(fileobj=wire) as payload:
                copy_limited(payload, archive, MAX_TAR)
            archive.seek(0)
            with tarfile.open(fileobj=archive, mode="r:", tarinfo=DockerHeader) as source, \
                    tarfile.open(fileobj=clean, mode="w", format=tarfile.USTAR_FORMAT) as target:
                sanitize(source, target, names, tag)
        require(refs.isdisjoint(ctr("ls", "-q").splitlines()), "release tag already present")
        clean.seek(0)
        ctr("import", "--platform", "linux/amd64", "-", stdin=clean)
        require(refs.issubset(ctr("ls", "-q").splitlines()), "missing imported image")


if __name__ == "__main__":
    os.umask(0o077)
    signal.alarm(600)
    try:
        receive(sys.argv[1:], sys.stdin.buffer)
    except Rejected as exc:
        sys.exit(str(exc))
    except (OSError, EOFError, LookupError, TypeError, ValueError, AttributeError,
            RecursionError, tarfile.TarError, zlib.error, subprocess.SubprocessError):
        sys.exit("invalid Docker archive or failed containerd import")
    print("Imported both Potok images", sys.argv[1])
