#!/bin/bash
# Gate for kindling NVFP4 TP=3 (strusty recipe, kindling a3c3a1d) served on the head :8888. Same harness, flags and seeds as glm-tf-v18-gate.sh.
# kindling "thinking off" = Reasoning Effort: Low (brief thinking), not a true no-think mode.
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888 API_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
cd ~/runs
echo "== $(date) needle (thinking default)";      python3 needle-kindling.py needle-kindling
echo "== $(date) decode receipt";                python3 glm-decode.py http://10.10.0.1:8888
echo "== $(date) tool-eval full no-think";       tool-eval-bench run --model $M $S --no-think
echo "== $(date) tool-eval hardmode no-think";   tool-eval-bench run --model $M --hardmode-only $S --no-think
echo "== $(date) prefill ladder (client TTFT)";  python3 prefill-ladder-ttft.py kindling-nvfp4-tp3
echo "== $(date) tool-eval full thinking";       tool-eval-bench run --model $M $S
echo "== $(date) tool-eval hardmode thinking";   tool-eval-bench run --model $M --hardmode-only $S
echo "== $(date) GATE DONE"
