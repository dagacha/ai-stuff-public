#!/bin/bash
# Gate for the GLM-5.3-Flash 2.5bpw TP=1 trial on spark-head :8890 (recipe 1210 @ 8dc9d93).
# Same harness commands as glm-tf-bf5f945-gate.sh (tool-eval) and the ed026ef report (VulcanBench).
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8890
M=GLM-5.3-Flash; S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 600"
echo "== $(date) tool-eval full no-think"; tool-eval-bench run --model $M $S --no-think
echo "== $(date) tool-eval hardmode no-think"; tool-eval-bench run --model $M --hardmode-only $S --no-think
echo "== $(date) tool-eval full think-on"; tool-eval-bench run --model $M $S
echo "== $(date) tool-eval hardmode think-on"; tool-eval-bench run --model $M --hardmode-only $S
echo "== $(date) TOOL-EVAL DONE"
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8890/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for s in v1 v1-carbyne v3; do
  echo "== $(date) vulcanbench $s"
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done
echo "== $(date) GATE DONE"
