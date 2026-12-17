#!/usr/bin/env python3
"""Turn a video or audio URL into a transcript folder.

Pipeline (see docs/podcast-transcribe-plan.md):

    VideoGrabber download -> MP4 guard -> afconvert/numpy decode
    -> Gemini inline request when the encoded body fits under 20 MB
    -> local whisper fallback otherwise (or when Gemini fails)
    -> transcript.txt, plus transcript_en.txt when the source is not English.

Environment overrides: PODCASTS_DIR, VIDEOGRABBER_BIN, GEMINI_API_KEY,
GEMINI_ENV_FILE, GEMINI_MODEL, GEMINI_API_URL, GEMINI_MAX_REQUEST_BYTES,
WHISPER_MODEL, PODCAST_SPEAKER_HINTS.
"""

from __future__ import annotations

import argparse
import base64
import http.client
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import wave
from pathlib import Path

import numpy as np

GEMINI_MAX_REQUEST_BYTES = 20_000_000
GEMINI_HEADROOM_BYTES = 2048
SETTINGS_SUITE = "com.local.videograbber.podcast-transcribe"
DEFAULT_GEMINI_URL = (
    "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
)
WORKER = Path(__file__).with_name("_whisper_worker.py")

PROMPT = """You transcribe podcasts. Return one JSON object with these keys:
- "language": the ISO 639-1 code of the speech.
- "transcript": the full transcript in the original language, one speaker turn
  per line, formatted "Speaker: text".
- "translation_en": a faithful English translation, or null when the language
  is English.

Label speakers by voice pitch, timbre, and cadence. Do not merge distinct
voices into one label, even when they sound similar. Use "Speaker 1",
"Speaker 2", and so on, unless speaker hints are given below.

{speaker_hints}

Do not add commentary, timestamps, or notes. Return only the JSON object."""


class PodcastError(Exception):
    """A user-facing failure. The message goes to stderr and exit code 1."""


class TranscriptTruncated(PodcastError):
    """Gemini stopped at MAX_TOKENS, so the transcript would be partial."""


# --------------------------------------------------------------------------
# naming and download
# --------------------------------------------------------------------------


def slugify(title: str) -> str:
    """Make a folder name that is safe on macOS and still readable."""
    name = title.strip()
    name = re.sub(r'[\\/:*?"<>|\x00-\x1f]', " - ", name)
    name = re.sub(r"\s+", " ", name).strip(" .-")
    name = name[:120].strip(" .-")
    return name or "podcast"


def allocate_output_dir(root: Path, title: str) -> Path:
    """Return a free subfolder path, adding -2, -3, ... on collision."""
    candidate = root / title
    counter = 2
    while candidate.exists():
        candidate = root / f"{title}-{counter}"
        counter += 1
    return candidate


def find_videograbber() -> str:
    override = os.environ.get("VIDEOGRABBER_BIN")
    if override:
        if not Path(override).is_file():
            raise PodcastError(f"VIDEOGRABBER_BIN does not exist: {override}")
        return override
    found = shutil.which("VideoGrabber")
    if found:
        return found
    default = Path.home() / "work/dagacha/video-app/.build/release/VideoGrabber"
    if default.exists():
        return str(default)
    raise PodcastError(
        "VideoGrabber not found. Set VIDEOGRABBER_BIN to the binary path."
    )


def parse_finished(stdout: str) -> Path:
    """Read the last 'finished: <path>' line that Video Grabber prints."""
    for line in reversed(stdout.splitlines()):
        if line.startswith("finished:"):
            path = line[len("finished:") :].strip()
            if path:
                return Path(path)
    raise PodcastError("Video Grabber did not print a 'finished: <path>' line")


def assert_mp4(media: Path) -> None:
    """Reject non-MP4 containers before the decode stage."""
    if media.suffix.lower() not in {".mp4", ".m4v"}:
        raise PodcastError(
            f"download is not an MP4 container: {media} "
            "(check the VideoGrabber non-MP4 policy)"
        )


def download(url: str, staging: Path, videograbber: str) -> str:
    # A fresh suite per run gives registered defaults (nonMP4Policy = ask) and
    # ignores saved preferences. The suite is deleted after the run.
    suite = f"{SETTINGS_SUITE}.{uuid.uuid4().hex}"
    env = dict(os.environ, VIDEOGRABBER_SETTINGS_SUITE=suite)
    try:
        result = subprocess.run(
            [videograbber, "--download", url, "--to", str(staging), "--mp4", "convert"],
            capture_output=True,
            text=True,
            env=env,
            timeout=60 * 30,
        )
    finally:
        clear_settings_suite(suite)
    output = result.stdout + "\n" + result.stderr
    if result.returncode != 0:
        raise PodcastError(
            f"VideoGrabber failed (exit {result.returncode}):\n{output.strip()}"
        )
    return output


def clear_settings_suite(suite: str) -> None:
    """Delete the per-run settings domain. Missing domains are not an error."""
    try:
        subprocess.run(["defaults", "delete", suite], capture_output=True, text=True)
    except OSError:
        pass


# --------------------------------------------------------------------------
# decode: afconvert -> CAF -> numpy -> WAV, with no ffmpeg
# --------------------------------------------------------------------------


def parse_caf(data: bytes) -> tuple[np.ndarray, int, int]:
    """Extract int16 PCM from a 32-byte-descriptor CAF file."""
    if data[:4] != b"caff":
        raise PodcastError("not a CAF file")
    offset = 8
    descriptor = None
    pcm = None
    while offset + 12 <= len(data):
        chunk_id = data[offset : offset + 4]
        size = struct.unpack(">q", data[offset + 4 : offset + 12])[0]
        if size < 0:
            raise PodcastError(f"unsupported CAF chunk size in {chunk_id!r}")
        body = offset + 12
        if chunk_id == b"desc":
            descriptor = data[body : body + size]
        elif chunk_id == b"data":
            pcm = data[body + 4 : body + size]  # skip the edit count
        offset = body + size
    if descriptor is None or pcm is None:
        raise PodcastError("CAF file has no desc or data chunk")
    if len(descriptor) < 32:
        raise PodcastError("CAF descriptor is too short")

    rate = struct.unpack(">d", descriptor[0:8])[0]
    format_id = descriptor[8:12]
    flags = struct.unpack(">I", descriptor[12:16])[0]
    channels = struct.unpack(">I", descriptor[24:28])[0]
    bits = struct.unpack(">I", descriptor[28:32])[0]
    if format_id != b"lpcm" or bits != 16:
        raise PodcastError(f"CAF is not 16-bit LPCM: {format_id!r}, {bits} bits")
    dtype = "<i2" if flags & 2 else ">i2"
    samples = np.frombuffer(pcm, dtype=dtype).astype(np.int16)
    if channels > 1:
        samples = samples.reshape(-1, channels).mean(axis=1).astype(np.int16)
    return samples, int(rate), channels


def pcm16_to_float(samples: np.ndarray) -> np.ndarray:
    return (samples.astype(np.float32) / 32768.0).astype(np.float32)


def write_wav(path: Path, samples: np.ndarray, rate: int = 16000) -> None:
    """Write a plain RIFF PCM16 WAV, not a WAVE_FORMAT_EXTENSIBLE container."""
    pcm = (np.clip(samples, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        wav.writeframes(pcm.tobytes())


def decode_media(media: Path, wav_path: Path, npy_path: Path) -> None:
    """Decode media to 16 kHz mono: WAV for Gemini, float32 .npy for whisper."""
    afconvert = shutil.which("afconvert")
    if not afconvert:
        raise PodcastError("afconvert not found; it is required to decode audio")
    caf_path = wav_path.with_suffix(".caf")
    result = subprocess.run(
        [
            "afconvert",
            "-f",
            "caff",
            "-d",
            "LEI16@16000",
            "-c",
            "1",
            str(media),
            str(caf_path),
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise PodcastError(
            "cannot decode audio; the media may have no audio stream:\n"
            + (result.stderr or result.stdout).strip()
        )
    try:
        samples, rate, _channels = parse_caf(caf_path.read_bytes())
    finally:
        caf_path.unlink(missing_ok=True)
    if rate != 16000:
        raise PodcastError(f"afconvert produced {rate} Hz audio, expected 16000 Hz")
    audio = pcm16_to_float(samples)
    np.save(npy_path, audio)
    write_wav(wav_path, audio, rate=16000)


# --------------------------------------------------------------------------
# Gemini route
# --------------------------------------------------------------------------


def build_gemini_body(audio: bytes, prompt: str) -> bytes:
    body = {
        "contents": [
            {
                "parts": [
                    {"text": prompt},
                    {
                        "inline_data": {
                            "mime_type": "audio/wav",
                            "data": base64.b64encode(audio).decode("ascii"),
                        }
                    },
                ]
            }
        ],
        "generationConfig": {"temperature": 0.1, "responseMimeType": "application/json"},
    }
    return json.dumps(body).encode("utf-8")


def request_fits_inline(
    size: int,
    cap: int = GEMINI_MAX_REQUEST_BYTES,
    headroom: int = GEMINI_HEADROOM_BYTES,
) -> bool:
    return size <= cap - headroom


def prompt_for(speaker_hints: str = "") -> str:
    hints = (
        f"Speaker hints: {speaker_hints}"
        if speaker_hints
        else "No speaker hints are available."
    )
    return PROMPT.format(speaker_hints=hints)


def parse_gemini_response(payload: dict) -> dict:
    if not isinstance(payload, dict):
        raise PodcastError("Gemini response is not a JSON object")
    feedback = payload.get("promptFeedback")
    if isinstance(feedback, dict) and feedback.get("blockReason"):
        raise PodcastError(f"Gemini blocked the request: {feedback['blockReason']}")
    candidates = payload.get("candidates")
    if not isinstance(candidates, list) or not candidates:
        raise PodcastError("Gemini returned no candidates")
    candidate = candidates[0]
    if not isinstance(candidate, dict):
        raise PodcastError("Gemini candidate is not an object")

    finish_reason = candidate.get("finishReason", "STOP")
    if not isinstance(finish_reason, str):
        raise PodcastError("Gemini finishReason is not a string")
    if finish_reason == "MAX_TOKENS":
        raise TranscriptTruncated(
            "Gemini stopped at MAX_TOKENS; the transcript would be truncated"
        )
    if finish_reason not in {"STOP", "FINISH_REASON_UNSPECIFIED"}:
        raise PodcastError(f"Gemini stopped unexpectedly: {finish_reason}")

    content = candidate.get("content")
    parts = content.get("parts") if isinstance(content, dict) else None
    if not isinstance(parts, list):
        raise PodcastError("Gemini candidate has no content parts")
    texts = []
    for part in parts:
        if not isinstance(part, dict) or "text" not in part:
            continue
        value = part["text"]
        if not isinstance(value, str):
            raise PodcastError("Gemini response part text is not a string")
        texts.append(value)
    text = "".join(texts).strip()
    if text.startswith("```"):
        text = re.sub(r"^```[A-Za-z]*\s*", "", text)
        text = re.sub(r"\s*```$", "", text)
    try:
        data = json.loads(text)
    except json.JSONDecodeError as exc:
        raise PodcastError(f"Gemini response is not valid JSON: {exc}") from exc
    if not isinstance(data, dict):
        raise PodcastError("Gemini response is not a JSON object")

    language = data.get("language")
    transcript = data.get("transcript")
    translation = data.get("translation_en")
    if not isinstance(language, str) or not language.strip():
        raise PodcastError("Gemini response has no language string")
    if not isinstance(transcript, str) or not transcript.strip():
        raise PodcastError("Gemini response has no transcript string")
    if translation is not None and not isinstance(translation, str):
        raise PodcastError("Gemini response translation_en is not a string or null")
    translation = translation.strip() if translation else None
    return {
        "language": language.strip(),
        "transcript": transcript.strip(),
        "translation_en": translation or None,
    }


def call_gemini(body: bytes, api_key: str, model: str, url: str, timeout: int) -> dict:
    endpoint = url.format(model=model)
    endpoint += ("&" if "?" in endpoint else "?") + urllib.parse.urlencode(
        {"key": api_key}
    )
    request = urllib.request.Request(
        endpoint, data=body, headers={"Content-Type": "application/json"}, method="POST"
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            raw = response.read()
    except urllib.error.HTTPError as exc:
        try:
            detail = exc.read().decode("utf-8", errors="replace")[:300]
        except (OSError, http.client.HTTPException) as read_error:
            detail = f"body could not be read: {read_error}"
        raise PodcastError(f"Gemini HTTP {exc.code}: {detail}") from exc
    except (
        urllib.error.URLError,
        TimeoutError,
        OSError,
        http.client.HTTPException,
    ) as exc:
        raise PodcastError(f"Gemini request failed: {exc}") from exc
    try:
        payload = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise PodcastError(f"Gemini response could not be decoded: {exc}") from exc
    return parse_gemini_response(payload)


def load_gemini_key() -> str:
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    if key:
        return key
    env_file = Path(
        os.environ.get("GEMINI_ENV_FILE", "~/.config/gemini/narration.env")
    ).expanduser()
    try:
        content = env_file.read_text()
    except FileNotFoundError:
        content = ""
    except (OSError, UnicodeDecodeError) as exc:
        raise PodcastError(
            f"cannot read GEMINI_ENV_FILE {env_file}: {exc}"
        ) from exc
    for line in content.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        if name.replace("export ", "").strip() == "GEMINI_API_KEY":
            key = value.strip().strip('"').strip("'")
            if key:
                return key
    raise PodcastError(
        f"no GEMINI_API_KEY in the environment or in {env_file}"
    )


# --------------------------------------------------------------------------
# whisper route
# --------------------------------------------------------------------------


def transcribe_with_whisper(npy_path: Path, result_path: Path, model: str) -> dict:
    uvx = shutil.which("uvx")
    if not uvx:
        raise PodcastError("uvx not found; install uv to use the whisper fallback")
    result = subprocess.run(
        [
            uvx,
            "--from",
            "openai-whisper",
            "python",
            str(WORKER),
            str(npy_path),
            str(result_path),
        ],
        capture_output=True,
        text=True,
        timeout=60 * 60,
    )
    if result.returncode != 0:
        tail = (result.stderr or result.stdout).strip()[-500:]
        raise PodcastError(f"whisper failed:\n{tail}")
    data = json.loads(result_path.read_text())
    transcript = str(data.get("transcript") or "").strip()
    if not transcript:
        raise PodcastError("whisper returned an empty transcript")
    translation = data.get("translation_en")
    translation = str(translation).strip() if translation is not None else None
    return {
        "language": str(data.get("language") or "").strip(),
        "transcript": transcript,
        "translation_en": translation or None,
    }


# --------------------------------------------------------------------------
# output
# --------------------------------------------------------------------------


def is_english(language: str) -> bool:
    return language.strip().lower().split("-")[0] in {"en", "eng", "english"}


def format_transcript(
    text: str, *, language: str, route: str, source: str, generated: str | None = None
) -> str:
    generated = generated or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    header = "\n".join(
        [
            f"# language: {language or 'unknown'}",
            f"# route: {route}",
            f"# source: {source}",
            f"# generated: {generated}",
        ]
    )
    return header + "\n\n" + text.strip() + "\n"


def write_transcripts(
    out_dir: Path,
    data: dict,
    *,
    route: str,
    source: str,
) -> list[Path]:
    if not is_english(data["language"]) and not data["translation_en"]:
        raise PodcastError(
            f"source language is {data['language'] or 'unknown'} "
            "but no English translation was produced"
        )

    written = []
    transcript_path = out_dir / "transcript.txt"
    transcript_path.write_text(
        format_transcript(
            data["transcript"],
            language=data["language"],
            route=route,
            source=source,
        )
    )
    written.append(transcript_path)

    if not is_english(data["language"]):
        english_path = out_dir / "transcript_en.txt"
        english_path.write_text(
            format_transcript(
                data["translation_en"],
                language="en",
                route=route,
                source=source,
            )
        )
        written.append(english_path)
    return written


# --------------------------------------------------------------------------
# orchestration
# --------------------------------------------------------------------------


def config() -> dict:
    return {
        "podcasts_dir": Path(
            os.environ.get("PODCASTS_DIR", "~/podcasts")
        ).expanduser(),
        "gemini_model": os.environ.get("GEMINI_MODEL", "gemini-3.8-flash"),
        "gemini_url": os.environ.get("GEMINI_API_URL", DEFAULT_GEMINI_URL),
        "gemini_timeout": int(os.environ.get("GEMINI_TIMEOUT", "300")),
        "gemini_max_bytes": int(
            os.environ.get("GEMINI_MAX_REQUEST_BYTES", str(GEMINI_MAX_REQUEST_BYTES))
        ),
        "whisper_model": os.environ.get("WHISPER_MODEL", "medium"),
        "speaker_hints": os.environ.get("PODCAST_SPEAKER_HINTS", "").strip(),
    }


def run(url: str) -> Path:
    settings = config()
    staging = Path(tempfile.mkdtemp(prefix="podcast-transcribe-"))
    try:
        videograbber = find_videograbber()
        print(f"downloading: {url}", file=sys.stderr)
        media = parse_finished(download(url, staging, videograbber))
        assert_mp4(media)
        if not media.is_file():
            raise PodcastError(f"VideoGrabber reported a missing file: {media}")

        title = slugify(media.stem)
        out_dir = allocate_output_dir(settings["podcasts_dir"], title)
        out_dir.mkdir(parents=True)
        shutil.move(str(media), str(out_dir / media.name))
        media_path = out_dir / media.name
        print(f"media: {media_path}", file=sys.stderr)

        wav_path = staging / "audio.wav"
        npy_path = staging / "audio.npy"
        decode_media(media_path, wav_path, npy_path)

        prompt = prompt_for(settings["speaker_hints"])
        body = build_gemini_body(wav_path.read_bytes(), prompt)

        if request_fits_inline(len(body), settings["gemini_max_bytes"]):
            try:
                data = call_gemini(
                    body,
                    load_gemini_key(),
                    settings["gemini_model"],
                    settings["gemini_url"],
                    settings["gemini_timeout"],
                )
                route = f"gemini:{settings['gemini_model']}"
            except TranscriptTruncated:
                raise
            except PodcastError as exc:
                reason = " ".join(str(exc).split())[:200]
                data = transcribe_with_whisper(
                    npy_path, staging / "whisper.json", settings["whisper_model"]
                )
                route = f"whisper:{settings['whisper_model']} (gemini failed: {reason})"
        else:
            print(
                f"request is {len(body)} bytes, over the inline cap; using whisper",
                file=sys.stderr,
            )
            data = transcribe_with_whisper(
                npy_path, staging / "whisper.json", settings["whisper_model"]
            )
            route = f"whisper:{settings['whisper_model']}"

        written = write_transcripts(out_dir, data, route=route, source=url)
        for path in written:
            print(f"wrote: {path}")
        return out_dir
    finally:
        shutil.rmtree(staging, ignore_errors=True)


# --------------------------------------------------------------------------
# self-test (the plan's unit-level checks, without pytest)
# --------------------------------------------------------------------------


def self_test() -> int:
    checks = 0

    def check(condition: bool, label: str) -> None:
        nonlocal checks
        checks += 1
        if not condition:
            raise AssertionError(label)

    check(slugify("Ep. 5: C++ / Rust?") == "Ep. 5 - C++ - Rust", "slug")
    check(slugify("...") == "podcast", "empty slug")
    check(len(slugify("x" * 500)) <= 120, "slug length")
    check(
        parse_finished("noise\nfinished: /tmp/a/Title.mp4\n") == Path("/tmp/a/Title.mp4"),
        "finished parse",
    )
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "Title").mkdir()
        (root / "Title-2").mkdir()
        check(allocate_output_dir(root, "Title").name == "Title-3", "collision")
        wave_path = root / "audio.wav"
        write_wav(wave_path, np.array([0.0, 0.5, -0.5], dtype=np.float32))
        with wave.open(str(wave_path), "rb") as wav:
            check(
                (wav.getnchannels(), wav.getsampwidth(), wav.getframerate())
                == (1, 2, 16000),
                "wav header",
            )
        check(
            not request_fits_inline(
                GEMINI_MAX_REQUEST_BYTES - GEMINI_HEADROOM_BYTES + 1
            ),
            "size gate",
        )
    print(f"PASS: {checks} checks")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Download a podcast URL and write its transcript folder."
    )
    parser.add_argument("url", nargs="?", help="video or audio URL")
    parser.add_argument("--self-test", action="store_true", help="run unit checks")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test()
    if not args.url:
        parser.error("the url argument is required")

    try:
        run(args.url)
    except PodcastError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    except subprocess.SubprocessError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
