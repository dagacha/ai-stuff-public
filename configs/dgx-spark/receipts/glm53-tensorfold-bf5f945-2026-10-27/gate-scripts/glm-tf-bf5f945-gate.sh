#!/bin/bash
# Gate for recipe main bf5f945 (v1.10 + patches 0098-0129, image v0.6.0-789e8f3bdfa2), stock 4bpw-TensorFold @ 078455ff, via the head proxy = real client path.
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
echo "== $(date) needle"
(cd ~/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold && API_URL=http://10.10.0.1:8888 python3 tools/needle.py needle-bf5f945)
echo "== $(date) tool-eval full no-think"; tool-eval-bench run --model $M $S --no-think
echo "== $(date) tool-eval hardmode no-think"; tool-eval-bench run --model $M --hardmode-only $S --no-think
echo "== $(date) tool-eval full think-on"; tool-eval-bench run --model $M $S
echo "== $(date) tool-eval hardmode think-on"; tool-eval-bench run --model $M --hardmode-only $S
echo "== $(date) GATE DONE"
