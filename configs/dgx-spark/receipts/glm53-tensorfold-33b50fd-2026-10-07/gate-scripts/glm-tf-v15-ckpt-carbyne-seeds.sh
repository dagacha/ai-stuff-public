#!/bin/bash
# Carbyne variance check for the stock v1.5 checkpoint: three explicit seeds (seedless runs replay: 17/22 twice).
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8888/v1 OPENAI_API_KEY=local-dummy
for seed in 101 202 303; do
  export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high","seed":'$seed'}'
  echo "== $(date) vulcanbench v1-carbyne c1 seed $seed"
  vulcanbench run --suite v1-carbyne --model openai:GLM-5.3-Flash-EXL3 --no-judges --max-concurrency 1
done
echo "== $(date) SEEDS DONE"
