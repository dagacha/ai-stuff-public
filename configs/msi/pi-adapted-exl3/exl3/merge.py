#!/usr/bin/env python3
"""Merge the pi-adapted LoRA into BF16 Qwen3.8-27B shard by shard (CPU, <8 GB RAM at a time).

Plain LoRA (no DoRA / rsLoRA): W' = W + (alpha / r) * B @ A.  Adapter keys
  base_model.model.<path>.lora_A.weight / .lora_B.weight  ->  base key <path>.weight
Every adapter pair must map to exactly one base tensor of matching shape, or the script aborts.
usage: merge.py BASE_DIR ADAPTER_DIR OUT_DIR [--dtype bf16|f32] [--only-shard N] [--stats-only]
  --dtype f32 keeps the merged tensors in float32 (all other tensors stay as they are)
"""
import json, os, shutil, sys, time
import torch
from safetensors import safe_open
from safetensors.torch import load_file, save_file

base, adir, out = sys.argv[1:4]
opts = sys.argv[4:]
dtype = opts[opts.index("--dtype") + 1] if "--dtype" in opts else "bf16"
only = int(opts[opts.index("--only-shard") + 1]) if "--only-shard" in opts else None
stats_only = "--stats-only" in opts

cfg = json.load(open(f"{adir}/adapter_config.json"))
assert cfg["peft_type"] == "LORA" and not cfg.get("use_dora") and not cfg.get("use_rslora"), cfg
scale = cfg["lora_alpha"] / cfg["r"]
ad = load_file(f"{adir}/adapter_model.safetensors")
pairs = {}
for k in ad:
    assert k.startswith("base_model.model.") and (".lora_A.weight" in k or ".lora_B.weight" in k), k
    path = k[len("base_model.model."):].replace(".lora_A.weight", "").replace(".lora_B.weight", "")
    pairs.setdefault(path + ".weight", {})["A" if ".lora_A." in k else "B"] = ad[k]
assert all(set(v) == {"A", "B"} for v in pairs.values())
index = json.load(open(f"{base}/model.safetensors.index.json"))
wmap = index["weight_map"]
missing = [k for k in pairs if k not in wmap]
assert not missing, f"{len(missing)} adapter targets not in base, e.g. {missing[:3]}"
print(f"adapter pairs={len(pairs)} scale={scale} dtype={dtype} base tensors={len(wmap)}", flush=True)

if not stats_only:
    os.makedirs(out, exist_ok=True)
shards = sorted(set(wmap.values()))
done = 0
tot_d2 = tot_e2 = 0.0
for si, shard in enumerate(shards, 1):
    if only and si != only:
        continue
    t0 = time.time()
    with safe_open(f"{base}/{shard}", "pt") as f:
        meta = f.metadata()
    tensors = load_file(f"{base}/{shard}")
    n = 0
    for k in list(tensors):
        if k not in pairs:
            continue
        W = tensors[k]
        A, B = pairs[k]["A"].float(), pairs[k]["B"].float()
        assert W.shape == (B.shape[0], A.shape[1]), (k, W.shape, A.shape, B.shape)
        delta = scale * (B @ A)
        merged = W.float() + delta
        if dtype == "bf16":
            new = merged.to(W.dtype)
            err = (new.float() - W.float()) - delta          # what bf16 rounding did to the update
            tot_d2 += float(delta.pow(2).sum()); tot_e2 += float(err.pow(2).sum())
            if n == 0:
                print(f"  {k}: |W| mean {W.float().abs().mean():.3e}  |delta| mean {delta.abs().mean():.3e}  "
                      f"changed {float((new != W).float().mean()) * 100:.1f}%  "
                      f"rel err of applied update {float(err.norm() / delta.norm()):.3f}", flush=True)
        else:
            new = merged
        tensors[k] = new
        n += 1
    done += n
    if not stats_only:
        save_file(tensors, f"{out}/{shard}", metadata=meta or {"format": "pt"})
    print(f"[{si}/{len(shards)}] {shard}: merged {n} of {len(tensors)} tensors in {time.time() - t0:.0f}s", flush=True)
    del tensors
if dtype == "bf16" and tot_d2:
    print(f"overall relative error of the applied update after bf16 rounding: {(tot_e2 / tot_d2) ** 0.5:.3f}")
if only or stats_only:
    sys.exit(0)
assert done == len(pairs), (done, len(pairs))
for f in os.listdir(base):
    if not f.endswith(".safetensors") and os.path.isfile(f"{base}/{f}"):
        shutil.copy2(f"{base}/{f}", f"{out}/{f}")
for f in ("chat_template.jinja", "tokenizer.json", "tokenizer_config.json"):   # card: take these from the adapter repo
    shutil.copy2(f"{adir}/{f}", f"{out}/{f}")
print(f"merged {done} tensors -> {out}")
