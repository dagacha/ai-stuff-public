#!/bin/bash
# Carbyne rerun for the stock v1.5 checkpoint (first run 17/22), same command as glm-tf-v15-ckpt-rest.sh.
cd ~/VulcanBench && source .venv/bin/activate
export OPENAI_BASE_URL=http://10.10.0.1:8888/v1 OPENAI_API_KEY=local-dummy
export VULCANBENCH_OPENAI_EXTRA_PAYLOAD='{"max_tokens":16000,"temperature":1.0,"top_p":0.95,"reasoning_effort":"high"}'
echo "== $(date) vulcanbench v1-carbyne c1 (rerun)"
vulcanbench run --suite v1-carbyne --model openai:GLM-5.3-Flash-EXL3 --no-judges --max-concurrency 1
echo "== $(date) CARBYNE2 DONE"
