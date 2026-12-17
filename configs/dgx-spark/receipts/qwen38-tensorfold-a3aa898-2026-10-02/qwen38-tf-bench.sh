#!/usr/bin/env bash
# Qwen3.8-Flash-Next on TensorFold v0.3.6.3 (spark-head, single Spark, recipe a3aa898, 5 x 262k int8, vision on), direct :8889.
# Recommended Qwen thinking-mode sampling (the recipe default): temp 1.0 / top_p 0.95 / top_k 20, thinking ON, seed 42.
# VulcanBench: concurrency 1, DEFAULT budgets, client guard max_tokens 16000.
export PATH=$HOME/.local/bin:$PATH
export TOOL_EVAL_BASE_URL=http://10.10.0.1:8889
M=Qwen3.8-Flash-Next
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 900 --backend-kwargs {\"max_tokens\":32768,\"top_k\":20}"
set -x
echo "### STAGE full-think $(date -Is)"
tool-eval-bench run --model $M $S
echo "### STAGE hard-think $(date -Is)"
tool-eval-bench run --model $M --hardmode-only $S
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8889/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"top_k":20}'
for s in v1 v1-carbyne v3; do
  echo "### STAGE vulcan-$s $(date -Is)"
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done
echo "### STAGE done $(date -Is)"
