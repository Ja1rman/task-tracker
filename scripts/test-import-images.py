#!/usr/bin/env python3
"""Offline tests for the worker receiver, with synthetic images and no real ctr."""

import gzip
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tarfile
import unittest
from unittest.mock import patch


path = Path(__file__).resolve().parents[1] / "deploy/ci/import-images.py"
spec = importlib.util.spec_from_file_location("receiver", path)
receiver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(receiver)
TAG = "a" * 40 + "-12345678901234-12345"
REFS = [f"localhost/potok-{app}:{TAG}" for app in ("backend", "frontend")]


def archive(entries):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w") as tar:
        for name, value in entries:
            if isinstance(value, tarfile.TarInfo):
                tar.addfile(value)
                continue
            data = value if isinstance(value, bytes) else json.dumps(value).encode()
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
    return buf.getvalue()


class ImportTest(unittest.TestCase):
    def setUp(self):
        self.manifest = []
        self.index = {"manifests": []}
        self.files = {"manifest.json": self.manifest, "index.json": self.index,
                      "oci-layout": {"imageLayoutVersion": "1.0.0"}, "repositories": {}}
        for i, ref in enumerate(REFS):
            layer = archive([("bin/app", ref.encode())])
            blob = gzip.compress(layer) if i else layer
            config = {"os": "linux", "architecture": "amd64", "rootfs": {
                "type": "layers", "diff_ids": ["sha256:" + hashlib.sha256(layer).hexdigest()]}}
            name = "blobs/sha256/" + hashlib.sha256(blob).hexdigest()
            cfg = "blobs/sha256/" + hashlib.sha256(json.dumps(config).encode()).hexdigest()
            self.files[name], self.files[cfg] = blob, config
            self.manifest.append({"RepoTags": [ref], "Layers": [name], "Config": cfg, "Extra": True})
            self.index["manifests"].append({"annotations": {
                "io.containerd.image.name": ref, "org.opencontainers.image.ref.name": TAG}})
        self.commands = []
        self.before = b"unrelated:existing\n"
        self.after = self.before + "\n".join(REFS).encode()
        mock = patch.object(receiver, "ctr", self.ctr)
        mock.start()
        self.addCleanup(mock.stop)

    def ctr(self, *args, stdin=None):
        self.commands.append(args)
        if args == ("ls", "-q"):
            return self.before if len(self.commands) == 1 else self.after
        self.assertEqual(args, ("import", "--platform", "linux/amd64", "-"))
        with tarfile.open(fileobj=stdin, mode="r:") as tar:
            self.assertEqual(set(tar.getnames()), {
                "manifest.json", "config-0.json", "config-1.json", "layer-0-0.tar", "layer-1-0.tar"})
            images = json.load(tar.extractfile("manifest.json"))
            self.assertEqual([x["RepoTags"] for x in images], [[name] for name in REFS])
            for image in images:
                self.assertEqual(set(image), {"Config", "RepoTags", "Layers"})
                raw = tar.extractfile(image["Layers"][0]).read()
                config = json.load(tar.extractfile(image["Config"]))
                self.assertEqual(config["rootfs"]["diff_ids"], ["sha256:" + hashlib.sha256(raw).hexdigest()])

    def run_import(self, extra=()):
        data = archive([*self.files.items(), *extra])
        receiver.receive([TAG], io.BytesIO(gzip.compress(data)))

    def reject(self, extra=()):
        with self.assertRaises(receiver.Rejected):
            self.run_import(extra)
        self.assertFalse(self.commands)

    def test_mixed_layers_and_oci(self):
        self.run_import()
        self.assertEqual(len(self.commands), 3)

    def test_classic_save(self):
        del self.files["index.json"], self.files["oci-layout"]
        self.run_import()

    def test_arguments(self):
        for args in ([], [TAG, TAG], ["-x"], [TAG.upper()], [TAG + "0"], [TAG + "\n"]):
            with self.assertRaises(receiver.Rejected):
                receiver.receive(args, io.BytesIO())
        self.assertFalse(self.commands)

    def test_docker_names(self):
        for tags in ([], ["other:image"], REFS, [REFS[1]]):
            self.manifest[0]["RepoTags"] = tags
            self.reject()
        self.manifest.pop()
        self.reject()

    def test_oci_names(self):
        annotations = self.index["manifests"][0]["annotations"]
        for key in list(annotations):
            with patch.dict(annotations, {key: "extra:tag"}):
                self.reject()
        self.index["manifests"].append({})
        self.reject()

    def test_layer_and_platform(self):
        image = self.manifest[0]
        with patch.dict(self.files[image["Config"]], {"architecture": "arm64"}):
            self.reject()
        with patch.dict(image, {"Layers": ["missing"]}):
            self.reject()
        self.files[image["Layers"][0]] = b"broken"
        self.reject()

    def test_headers(self):
        for name in ("../outside", "/absolute", "a/../file", "manifest.json"):
            self.reject([(name, b"")])
        for kind in (tarfile.SYMTYPE, tarfile.LNKTYPE, tarfile.CHRTYPE, tarfile.XHDTYPE):
            info = tarfile.TarInfo("danger")
            info.type = kind
            self.reject([("danger", info)])

    def test_limits(self):
        for constant, size in (("MAX_WIRE", 64), ("MAX_TAR", 512), ("MAX_LAYERS", 12000)):
            with patch.object(receiver, constant, size):
                self.reject()

    def test_replay(self):
        self.before = REFS[1].encode()
        with self.assertRaisesRegex(receiver.Rejected, "already present"):
            self.run_import()
        self.assertEqual(self.commands, [("ls", "-q")])

    def test_missing_after_import(self):
        self.after = REFS[0].encode()
        with self.assertRaisesRegex(receiver.Rejected, "missing imported"):
            self.run_import()


if __name__ == "__main__":
    unittest.main()
