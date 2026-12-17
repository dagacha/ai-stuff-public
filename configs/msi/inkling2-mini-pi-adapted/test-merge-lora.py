#!/usr/bin/env python3
"""Tests for merge-lora.py on a small synthetic release. No GPU, no network. Needs numpy.
usage: test-merge-lora.py
"""
import json, os, pathlib, struct, subprocess, sys, tempfile

import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
MERGE = HERE / "merge-lora.py"
SHARD = "model-00001-of-00001.safetensors"
SCALE = 2.0  # lora_alpha 64 / r 32


def to_bf16(x):
    """float32 -> BF16 bits, round to nearest even."""
    u = np.ascontiguousarray(x, dtype=np.float32).view(np.uint32)
    return ((u + 0x7FFF + ((u >> 16) & 1)) >> 16).astype(np.uint16)


def from_bf16(b):
    return (b.astype(np.uint32) << 16).view(np.float32)


def write_st(path, tensors, metadata=None):
    """tensors: {name: (dtype name, shape, bytes)} in file order."""
    head, blob = {}, b""
    if metadata:
        head["__metadata__"] = metadata
    for name, (dtype, shape, data) in tensors.items():
        head[name] = {"dtype": dtype, "shape": list(shape), "data_offsets": [len(blob), len(blob) + len(data)]}
        blob += data
    h = json.dumps(head).encode()
    h += b" " * (-len(h) % 8)
    path.write_bytes(struct.pack("<Q", len(h)) + h + blob)


def read_st(path):
    raw = path.read_bytes()
    n = struct.unpack("<Q", raw[:8])[0]
    head = json.loads(raw[8:8 + n])
    return head, {k: raw[8 + n + v["data_offsets"][0]:8 + n + v["data_offsets"][1]] for k, v in head.items() if k != "__metadata__"}


def make(root, rng, *, a_cols=6, extra_pair=False):
    """A release with two target tensors and three others, and an adapter for the two targets."""
    base, adapter = root / "base", root / "adapter"
    base.mkdir(); adapter.mkdir()
    w = {"model.llm.layers.0.attn.wq_du.weight": rng.standard_normal((8, 6), dtype=np.float32),
         "model.llm.layers.1.attn.wo_ud.weight": rng.standard_normal((6, 6), dtype=np.float32)}
    tensors = {"model.llm.layers.0.experts.codes": ("U8", (40,), rng.integers(0, 256, 40, dtype=np.uint8).tobytes())}
    for k, v in w.items():
        tensors[k] = ("BF16", v.shape, to_bf16(v).tobytes())
    tensors["model.llm.layers.0.attn.wr_du.weight"] = ("BF16", (4, 6), to_bf16(rng.standard_normal((4, 6), dtype=np.float32)).tobytes())
    tensors["model.llm.layers.0.attn_norm.weight"] = ("F32", (6,), rng.standard_normal(6, dtype=np.float32).tobytes())
    write_st(base / SHARD, tensors, {"format": "pt"})
    (base / "model.safetensors.index.json").write_text(json.dumps({"weight_map": {k: SHARD for k in tensors}}))
    (base / "config.json").write_text('{"model_type": "test"}')
    write_st(base / "mtp.safetensors", {"mtp.x": ("F32", (2,), np.float32([1, 2]).tobytes())})
    lora, ad = {}, {}
    for k, v in w.items():
        path = "base_model.model." + k[:-len(".weight")]
        a = rng.standard_normal((2, a_cols), dtype=np.float32)
        b = rng.standard_normal((v.shape[0], 2), dtype=np.float32)
        lora[k] = (a, b)
        ad[path + ".lora_A.weight"] = ("F32", a.shape, a.tobytes())
        ad[path + ".lora_B.weight"] = ("F32", b.shape, b.tobytes())
    if extra_pair:
        ad["base_model.model.model.llm.layers.9.attn.wq_du.lora_A.weight"] = ("F32", (2, 6), np.zeros((2, 6), np.float32).tobytes())
        ad["base_model.model.model.llm.layers.9.attn.wq_du.lora_B.weight"] = ("F32", (8, 2), np.zeros((8, 2), np.float32).tobytes())
    write_st(adapter / "adapter_model.safetensors", ad, {"format": "pt"})
    (adapter / "adapter_config.json").write_text(json.dumps(
        {"peft_type": "LORA", "r": 32, "lora_alpha": 64, "use_dora": False, "use_rslora": False}))
    return base, adapter, lora


def run(base, adapter, out):
    return subprocess.run([sys.executable, str(MERGE), str(base), str(adapter), str(out)], capture_output=True, text=True)


def test_merge():
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        base, adapter, lora = make(root, np.random.default_rng(1))
        base_bytes = (base / SHARD).read_bytes()
        r = run(base, adapter, root / "out")
        assert r.returncode == 0, r.stdout + r.stderr
        assert (base / SHARD).read_bytes() == base_bytes, "the base release changed"
        bh, bt = read_st(base / SHARD)
        oh, ot = read_st(root / "out" / SHARD)
        assert oh == bh, "the header changed"
        for k in bt:
            if k in lora:
                a, b = lora[k]
                want = from_bf16(np.frombuffer(bt[k], np.uint16)) + (SCALE * (b @ a)).ravel()
                got = from_bf16(np.frombuffer(ot[k], np.uint16))
                assert ot[k] != bt[k], f"{k} was not merged"
                assert np.all(np.abs(got - want) <= np.abs(want) * 2.0 ** -8 + 1e-30), f"{k}: not W + scale * B @ A in BF16"
                assert ot[k] == to_bf16(want).tobytes(), f"{k}: not rounded to nearest even"
            else:
                assert ot[k] == bt[k], f"{k} changed"
        for f in ("config.json", "mtp.safetensors", "model.safetensors.index.json"):
            assert (root / "out" / f).read_bytes() == (base / f).read_bytes(), f"{f} not copied"


def test_refuses_target_not_in_base():
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        base, adapter, _ = make(root, np.random.default_rng(2), extra_pair=True)
        r = run(base, adapter, root / "out")
        assert r.returncode != 0, "an adapter target that is not in the base was accepted"
        assert not (root / "out" / SHARD).exists(), "a release was written"


def test_refuses_shape_mismatch():
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        base, adapter, _ = make(root, np.random.default_rng(3), a_cols=5)
        r = run(base, adapter, root / "out")
        assert r.returncode != 0, "a shape mismatch was accepted"
        assert not (root / "out" / SHARD).exists(), "a release was written"


def test_refuses_existing_out():
    with tempfile.TemporaryDirectory() as d:
        root = pathlib.Path(d)
        base, adapter, _ = make(root, np.random.default_rng(4))
        (root / "out").mkdir()
        (root / "out" / "keep").write_text("x")
        r = run(base, adapter, root / "out")
        assert r.returncode != 0, "an OUT directory with files was overwritten"


if __name__ == "__main__":
    for name, fn in sorted(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            print("ok", name)
    print("ALL OK")
