#!/bin/bash
# Short re-gate after the v1.5 upgrade (TR3 checkpoint kept), via the head proxy = real client path.
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
echo "== $(date) tool-eval full no-think"
tool-eval-bench run --model $M $S --no-think
echo "== $(date) tool-eval hardmode no-think"
tool-eval-bench run --model $M --hardmode-only $S --no-think
echo "== $(date) SHORT GATE DONE"
