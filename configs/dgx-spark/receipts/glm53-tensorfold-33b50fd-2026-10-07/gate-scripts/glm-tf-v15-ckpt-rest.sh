#!/bin/bash
# Rest of the gate for the stock v1.5 checkpoint (4bpw-TensorFold @ 078455ff) via the head proxy 10.10.0.1:8888 —
# same commands as the ed026ef run (glm-tf-think.sh + glm-tf-gate.sh).
export PATH=$HOME/.local/bin:$PATH TOOL_EVAL_BASE_URL=http://10.10.0.1:8888
M=GLM-5.3-Flash-EXL3
S="--seed 42 --temperature 1.0 --top-p 0.95 --timeout 900 --backend-kwargs {\"max_tokens\":32768,\"reasoning_effort\":\"high\"}"
echo "== $(date) tool-eval full think-on"; tool-eval-bench run --model $M $S
echo "== $(date) tool-eval hardmode think-on"; tool-eval-bench run --model $M --hardmode-only $S
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8888/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
for s in v1 v1-carbyne v3; do
  echo "== $(date) vulcanbench $s c1"
  vulcanbench run --suite $s --model openai:$M --no-judges --max-concurrency 1
done
echo "== $(date) REST DONE"
