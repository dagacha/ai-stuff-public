#!/usr/bin/env python3
"""Transcribe a float32 16 kHz .npy array with whisper.

Runs inside the `uvx --from openai-whisper` environment. Whisper shells out to
ffmpeg even for a .wav path, so it gets a numpy array.

Usage: python _whisper_worker.py <audio.npy> <result.json>
"""

import json
import os
import sys

import numpy as np


def can_translate(model_name: str, model: object) -> bool:
    """The turbo model does not translate. Whisper documents that turbo
    returns the source language even with task="translate". A checkpoint path
    can hide the name, so also check the architecture: turbo has 32 encoder
    layers and 4 decoder layers."""
    if "turbo" in model_name.lower():
        return False
    dims = getattr(model, "dims", None)
    if dims is None:
        return True
    return not (
        getattr(dims, "n_audio_layer", 0) >= 32
        and getattr(dims, "n_text_layer", 0) <= 4
    )


def main() -> int:
    npy_path, result_path = sys.argv[1], sys.argv[2]
    model_name = os.environ.get("WHISPER_MODEL", "medium")
    # Whisper forces language="en" for English-only models, so it cannot detect
    # a non-English source. Reject these before the transcription pass.
    if model_name.lower().endswith(".en"):
        raise SystemExit(
            f"whisper model {model_name} is English-only; "
            "this workflow detects language automatically, so use a "
            "multilingual model"
        )
    import whisper  # imported here so --help and tests do not need the model

    model = whisper.load_model(model_name)
    if not model.is_multilingual:
        raise SystemExit(
            f"whisper model {model_name} is English-only; "
            "this workflow detects language automatically, so use a "
            "multilingual model"
        )
    audio = np.load(npy_path)

    first = model.transcribe(audio, fp16=False)
    language = (first.get("language") or "").strip()
    data = {
        "language": language,
        "transcript": (first.get("text") or "").strip(),
        "translation_en": None,
    }
    if language != "en":
        if not can_translate(model_name, model):
            raise SystemExit(
                f"whisper model {model_name} cannot translate; "
                "use tiny, base, small, medium, or large"
            )
        translated = model.transcribe(audio, task="translate", fp16=False)
        data["translation_en"] = (translated.get("text") or "").strip()

    with open(result_path, "w") as handle:
        json.dump(data, handle)
    return 0


if __name__ == "__main__":
    sys.exit(main())
