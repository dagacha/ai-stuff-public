#!/bin/bash
# GLM-5.3-Flash on TensorFold (gn100+gx10) via the head proxy 10.10.0.1:8888 — same commands as the 6599585 report.
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
echo "== $(date) tool-eval full no-think"
tool-eval-bench run --model $M $S --no-think
echo "== $(date) tool-eval hardmode no-think"
tool-eval-bench run --model $M --hardmode-only $S --no-think
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8888/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for s in v1 v1-carbyne v3; do
  echo "== $(date) vulcanbench $s c1"
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done
echo "== $(date) GATE DONE"
