#!/bin/bash
# Downloads and prepares all inputs of the Inkling pilot in ~/inkling. Does not use the GPU.
# Each file has a pinned source and a SHA-256. Any failed download, check or step stops the script.
# The last step writes ~/inkling/SETUP_OK; pilot.sh does not start without it.
#   bash fetch.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
I=${INKLING_HOME:-$HOME/inkling}
REL=https://github.com/Niko1221/Strata/releases/download/v0.2.19
HF=https://huggingface.co/strata-engine/Inkling-2-Mini-Strata/resolve/04996a1e2c45009b6a04f2af126cb6bdb2ba3587
rm -f "$I/SETUP_OK"
mkdir -p "$I/dl" "$I/model" "$I/engine" "$I/control" "$I/tokenizer"
get() {  # get URL FILE SHA256
  curl -fsSL -C - -o "$2" "$1"
  echo "$3  $2" | sha256sum -c -
}
get $REL/strata-inkling-0.1.65-linux-x86_64-cuda-cuda13.tar.gz "$I/dl/engine.tar.gz" b5131c902915851098dce383c88b1c4a7418aa2a5047892882e86f6a369dbf86
get $REL/strata-control-0.1.65-linux-x86_64.tar.gz "$I/dl/control.tar.gz" b44caf1980731edf2a0cdf9170cffdd8d240da87663016b6cb04f612582300d3
get $HF/tokenizer.json "$I/model/tokenizer.json" 7f332727f9a3f093dd452a39cc978e6757627e5dad1b0673aa4e75174f236dd6
get $HF/chat_template.jinja "$I/model/chat_template.jinja" 53a9035f3255945704b5857657cfb00c1165090c0641c4f782a0cbf268cc16dc
get $HF/Inkling-2-Mini-Vision.strata "$I/model/Inkling-2-Mini-Vision.strata" 6589eff47f9c20bc3a032faa3d449f10bf4f04a84cc6b2ee8a44d51d2b6fc677
get $HF/Inkling-2-Mini-SQ-20.strata "$I/model/Inkling-2-Mini-SQ-20.strata" 0bbfd52344f0dd4779a7807b5f73554a812f24c035e6877b63cd0d499f7e1b97
tar -xzf "$I/dl/engine.tar.gz" -C "$I/engine"
tar -xzf "$I/dl/control.tar.gz" -C "$I/control"
# The tokenizer folder, with the control package's own Python and converter. Also prints Strata's VRAM plan.
INKLING_HOME=$I "$I/control/python/bin/python3" "$HERE/prep.py"
[ -x "$I/engine/strata-inkling" ] && [ -x "$I/control/bin/strata" ] && [ -f "$I/tokenizer/vocab.json" ]
touch "$I/SETUP_OK"
echo "SETUP_OK"
