#!/usr/bin/env bash
# Qwen3.8-Flash-Next on TensorFold v0.6.1 (spark-head, single Spark, recipe 4c0dea8 = 0.6.0, 5 x 262k int8, vision on, local image +xgrammar 0.2.8), direct :8889.
# Recommended Qwen thinking-mode sampling (the recipe default): temp 1.0 / top_p 0.95 / top_k 20, thinking ON, seed 42.
export PATH=$HOME/.local/bin:$PATH
export TOOL_EVAL_BASE_URL=http://10.10.0.1:8889
M=Qwen3.8-Flash-Next
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 900 --backend-kwargs {\"max_tokens\":32768,\"top_k\":20}"
set -x
echo "### STAGE full-think $(date -Is)"
tool-eval-bench run --model $M $S
echo "### STAGE hard-think $(date -Is)"
tool-eval-bench run --model $M --hardmode-only $S
echo "### STAGE done $(date -Is)"
