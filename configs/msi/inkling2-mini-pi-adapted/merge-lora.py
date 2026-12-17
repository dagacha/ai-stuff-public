#!/usr/bin/env python3
"""Merge the pi-adapted LoRA into a copy of the official Inkling 2 Mini release (CPU, numpy only).

The release stores the attention projections as BF16 and the experts as NVFP4 / MXFP8. The adapter
changes only attention projections, so the merge rewrites those tensors and copies all other bytes.
Plain LoRA (no DoRA / rsLoRA): W' = W + (alpha / r) * B @ A, calculated in float32, stored as BF16.
Adapter keys
  base_model.model.<path>.lora_A.weight / .lora_B.weight  ->  base key <path>.weight
Each adapter pair must map to one BF16 base tensor of the matching shape, or the script stops
before it writes.
usage: merge-lora.py BASE_DIR ADAPTER_DIR OUT_DIR
  ADAPTER_DIR is the adapter's vllm/ directory (the release's own tensor names).
  OUT_DIR must be absent or empty. BASE_DIR is not changed.
"""
import json, pathlib, shutil, struct, sys

import numpy as np

PREFIX = "base_model.model."


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def header(path):
    """The safetensors header and the file offset of the tensor data."""
    with open(path, "rb") as f:
        n = struct.unpack("<Q", f.read(8))[0]
        return json.loads(f.read(n)), 8 + n


def to_bf16(x):
    """float32 -> BF16 bits, round to nearest even."""
    u = np.ascontiguousarray(x, dtype=np.float32).view(np.uint32)
    return ((u + 0x7FFF + ((u >> 16) & 1)) >> 16).astype(np.uint16)


def from_bf16(b):
    return (b.astype(np.uint32) << 16).view(np.float32)


def main():
    if len(sys.argv) != 4:
        die("usage: merge-lora.py BASE_DIR ADAPTER_DIR OUT_DIR")
    base, adir, out = (pathlib.Path(p) for p in sys.argv[1:4])

    cfg = json.loads((adir / "adapter_config.json").read_text())
    if cfg.get("peft_type") != "LORA" or cfg.get("use_dora") or cfg.get("use_rslora"):
        die("the adapter is not a plain LoRA")
    scale = cfg["lora_alpha"] / cfg["r"]

    ahead, aoff = header(adir / "adapter_model.safetensors")
    araw = np.memmap(adir / "adapter_model.safetensors", dtype=np.uint8, mode="r")
    pairs = {}
    for k, v in ahead.items():
        if k == "__metadata__":
            continue
        side = "A" if k.endswith(".lora_A.weight") else "B" if k.endswith(".lora_B.weight") else None
        if side is None or not k.startswith(PREFIX) or v["dtype"] != "F32":
            die(f"adapter tensor not understood: {k} {v['dtype']}")
        s, e = v["data_offsets"]
        x = np.frombuffer(araw[aoff + s:aoff + e], dtype=np.float32).reshape(v["shape"])
        pairs.setdefault(k[len(PREFIX):-len(".lora_A.weight")] + ".weight", {})[side] = x
    if not pairs or any(set(p) != {"A", "B"} for p in pairs.values()):
        die("the adapter has a lora_A without a lora_B, or no tensors")

    wmap = json.loads((base / "model.safetensors.index.json").read_text())["weight_map"]
    missing = [k for k in pairs if k not in wmap]
    if missing:
        die(f"{len(missing)} adapter targets are not in the base, e.g. {missing[:3]}")
    heads = {shard: header(base / shard) for shard in sorted({wmap[k] for k in pairs})}
    for k, p in pairs.items():
        t = heads[wmap[k]][0][k]
        want = [p["B"].shape[0], p["A"].shape[1]]
        if t["dtype"] != "BF16" or t["shape"] != want or p["A"].shape[0] != p["B"].shape[1]:
            die(f"{k}: base {t['dtype']} {t['shape']}, adapter A {list(p['A'].shape)} B {list(p['B'].shape)}")

    if out.exists() and any(out.iterdir()):
        die(f"{out} is not empty")
    print(f"adapter pairs={len(pairs)} scale={scale} shards={list(heads)}", flush=True)
    shutil.copytree(base, out, ignore=shutil.ignore_patterns(".cache"), dirs_exist_ok=True)

    d2 = e2 = 0.0
    for shard, (head, off) in heads.items():
        with open(out / shard, "r+b") as f:
            for k, p in pairs.items():
                if wmap[k] != shard:
                    continue
                s, e = head[k]["data_offsets"]
                f.seek(off + s)
                w = from_bf16(np.frombuffer(f.read(e - s), dtype=np.uint16))
                delta = (scale * (p["B"] @ p["A"])).ravel()
                new = to_bf16(w + delta)
                err = (from_bf16(new) - w) - delta  # what the BF16 rounding did to the update
                d2 += float(np.dot(delta, delta)); e2 += float(np.dot(err, err))
                f.seek(off + s)
                f.write(new.tobytes())
    print(f"merged {len(pairs)} tensors -> {out}")
    if d2:
        print(f"relative error of the applied update after BF16 rounding: {(e2 / d2) ** 0.5:.3f}")


if __name__ == "__main__":
    main()
