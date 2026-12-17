"""Tests for podcast_transcribe.py and the podcast-transcribe.sh wrapper.

Run with: python3 -m pytest scripts/tests/test_podcast_transcribe.py -q
"""

from __future__ import annotations

import json
import os
import shutil
import struct
import subprocess
import sys
import threading
import uuid
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import numpy as np
import pytest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "scripts" / "podcast_transcribe.py"
WRAPPER = REPO / "scripts" / "podcast-transcribe.sh"
WORKER = REPO / "scripts" / "_whisper_worker.py"

sys.path.insert(0, str(REPO / "scripts"))
import podcast_transcribe as pt  # noqa: E402


# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------


def build_caf(pcm: bytes, rate: int = 16000, channels: int = 1) -> bytes:
    """Build a CAF file shaped like `afconvert -d LEI16` output."""
    desc = (
        struct.pack(">d", float(rate))
        + b"lpcm"
        + struct.pack(">IIIII", 2, 2, 1, channels, 16)
    )
    data = b"data" + struct.pack(">q", len(pcm) + 4) + struct.pack(">I", 0) + pcm
    return b"caff\x00\x01\x00\x00" + b"desc" + struct.pack(">q", len(desc)) + desc + data


def make_wav(path: Path, seconds: float = 0.5, rate: int = 16000) -> Path:
    frames = int(seconds * rate)
    samples = np.zeros(frames, dtype="<i2")
    samples[::2] = 8000  # recognizable non-silence
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        wav.writeframes(samples.tobytes())
    return path


def make_mp4(path: Path, source_wav: Path) -> Path:
    if shutil.which("afconvert") is None:
        pytest.skip("afconvert is required for the media fixture")
    result = subprocess.run(
        ["afconvert", "-f", "mp4f", "-d", "aac", str(source_wav), str(path)],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        pytest.skip(f"afconvert cannot make an AAC MP4 here: {result.stderr}")
    return path


class _StubHandler(BaseHTTPRequestHandler):
    responses: list[tuple[int, dict]] = []
    requests = 0
    truncate = False

    def do_POST(self) -> None:  # noqa: N802 (http.server API)
        length = int(self.headers.get("content-length", "0"))
        self.rfile.read(length)
        type(self).requests += 1
        status, payload = self.responses.pop(0)
        body = payload if isinstance(payload, bytes) else json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", "100" if type(self).truncate else str(len(body)))
        self.end_headers()
        self.wfile.write(body[:1] if type(self).truncate else body)

    def log_message(self, *args: object) -> None:
        pass


@pytest.fixture()
def gemini_stub():
    handler = type(
        "Handler", (_StubHandler,), {"responses": [], "requests": 0, "truncate": False}
    )
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield handler, f"http://127.0.0.1:{server.server_port}/mock"
    finally:
        server.shutdown()
        server.server_close()


def gemini_payload(language: str, transcript: str, translation: str | None) -> dict:
    structure = {
        "language": language,
        "transcript": transcript,
        "translation_en": translation,
    }
    return {
        "candidates": [
            {
                "finishReason": "STOP",
                "content": {"parts": [{"text": json.dumps(structure)}]},
            }
        ]
    }


@pytest.fixture()
def fake_tools(tmp_path: Path, request: pytest.FixtureRequest) -> dict[str, str]:
    """A fake VideoGrabber and uvx, plus a real AAC MP4 to hand back."""
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()

    wav = make_wav(tmp_path / "seed.wav")
    media = make_mp4(tmp_path / "seed.mp4", wav)

    downloader = bin_dir / "VideoGrabber"
    downloader.write_text(
        "#!/bin/bash\n"
        "set -eu\n"
        "to=''\n"
        "while [ $# -gt 0 ]; do\n"
        "  case \"$1\" in\n"
        "    --to) to=\"$2\"; shift 2 ;;\n"
        "    --download|--mp4) shift 2 ;;\n"
        "    *) shift ;;\n"
        "  esac\n"
        "done\n"
        "echo \"${VIDEOGRABBER_SETTINGS_SUITE:-unset}\" >> \"${SUITE_LOG:-/dev/null}\"\n"
        "if [ \"${FAKE_FAIL:-0}\" = \"1\" ]; then echo 'engine: boom' >&2; exit 7; fi\n"
        "name=\"Test Title.${FAKE_EXT:-mp4}\"\n"
        "cp \"$MEDIA_SRC\" \"$to/$name\"\n"
        "echo \"finished: $to/$name\"\n"
    )
    downloader.chmod(0o755)

    uvx = bin_dir / "uvx"
    uvx.write_text(
        "#!/usr/bin/env python3\n"
        "import json, os, sys\n"
        "open(os.environ['UVX_MARKER'], 'w').write('called')\n"
        "if os.environ.get('FAKE_UVX_FAIL'):\n"
        "    sys.stderr.write('whisper model turbo cannot translate\\n')\n"
        "    sys.exit(1)\n"
        "json.dump({'language': 'es', 'transcript': 'Hola mundo.',\n"
        "           'translation_en': 'Hello world.'}, open(sys.argv[-1], 'w'))\n"
    )
    uvx.chmod(0o755)

    defaults = bin_dir / "defaults"
    defaults.write_text(
        "#!/bin/bash\n"
        "echo \"defaults $*\" >> \"${DEFAULTS_LOG:-/dev/null}\"\n"
        "exit 0\n"
    )
    defaults.chmod(0o755)

    return {"bin": str(bin_dir), "media": str(media), "uvx_marker": str(tmp_path / "uvx-called")}


def base_env(
    tmp_path: Path,
    fake_tools: dict[str, str],
    gemini_url: str,
    **extra: str,
) -> dict[str, str]:
    env = dict(os.environ)
    env.update(
        {
            "PATH": fake_tools["bin"] + os.pathsep + env["PATH"],
            "MEDIA_SRC": fake_tools["media"],
            "UVX_MARKER": fake_tools["uvx_marker"],
            "TMPDIR": str(tmp_path / "tmp"),
            "PODCASTS_DIR": str(tmp_path / "podcasts"),
            "VIDEOGRABBER_BIN": str(Path(fake_tools["bin"]) / "VideoGrabber"),
            "GEMINI_API_KEY": "test-key",
            "GEMINI_API_URL": gemini_url,
            "GEMINI_MODEL": "gemini-test",
            "WHISPER_MODEL": "tiny",
            "GEMINI_ENV_FILE": str(tmp_path / "no-such.env"),
        }
    )
    (tmp_path / "tmp").mkdir(exist_ok=True)
    env.update(extra)
    return env


def run_cli(url: str, env: dict[str, str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(SCRIPT), url],
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
    )


# --------------------------------------------------------------------------
# slug and output directory
# --------------------------------------------------------------------------


def test_slugify_makes_a_safe_folder_name() -> None:
    assert pt.slugify("Ep. 5: C++ / Rust?") == "Ep. 5 - C++ - Rust"


def test_slugify_keeps_unicode_and_caps_length() -> None:
    assert pt.slugify("Café Société") == "Café Société"
    assert len(pt.slugify("x" * 500)) <= 120


def test_slugify_empty_title_falls_back() -> None:
    assert pt.slugify("  ...  ") == "podcast"


def test_allocate_output_dir_suffixes_collisions(tmp_path: Path) -> None:
    (tmp_path / "Title").mkdir()
    (tmp_path / "Title-2").mkdir()
    assert pt.allocate_output_dir(tmp_path, "Title").name == "Title-3"
    assert pt.allocate_output_dir(tmp_path, "Fresh").name == "Fresh"


# --------------------------------------------------------------------------
# Video Grabber output
# --------------------------------------------------------------------------


def test_parse_finished_finds_the_media_path() -> None:
    stdout = "engine: downloading\nfinished: /tmp/a b/My Title.mp4\ndone\n"
    assert pt.parse_finished(stdout) == Path("/tmp/a b/My Title.mp4")


def test_parse_finished_rejects_missing_line() -> None:
    with pytest.raises(pt.PodcastError, match="finished"):
        pt.parse_finished("engine: failed\n")


def test_container_guard_rejects_webm(tmp_path: Path) -> None:
    with pytest.raises(pt.PodcastError, match="webm"):
        pt.assert_mp4(tmp_path / "clip.webm")
    pt.assert_mp4(tmp_path / "clip.m4v")
    pt.assert_mp4(tmp_path / "clip.MP4")


# --------------------------------------------------------------------------
# decode path
# --------------------------------------------------------------------------


def test_parse_caf_extracts_pcm_samples() -> None:
    pcm = np.array([0, 100, -100, 32767, -32768], dtype="<i2").tobytes()
    samples, rate, channels = pt.parse_caf(build_caf(pcm))
    assert rate == 16000
    assert channels == 1
    assert samples.dtype == np.int16
    assert samples.tolist() == [0, 100, -100, 32767, -32768]


def test_pcm16_to_float_normalizes() -> None:
    floats = pt.pcm16_to_float(np.array([-32768, 0, 32767], dtype=np.int16))
    assert floats.dtype == np.float32
    assert floats[0] == pytest.approx(-1.0)
    assert floats[1] == 0.0
    assert floats[2] == pytest.approx(0.99997, abs=1e-4)


def test_write_wav_writes_standard_pcm16_container(tmp_path: Path) -> None:
    path = tmp_path / "audio.wav"
    pt.write_wav(path, np.array([0.0, 0.5, -0.5], dtype=np.float32))
    raw = path.read_bytes()
    assert raw[:4] == b"RIFF"
    assert raw[8:12] == b"WAVE"
    assert struct.unpack("<I", raw[16:20])[0] == 16  # plain fmt chunk, not EXTENSIBLE
    with wave.open(str(path), "rb") as wav:
        assert (wav.getnchannels(), wav.getsampwidth(), wav.getframerate()) == (1, 2, 16000)
        assert wav.getnframes() == 3
        values = np.frombuffer(wav.readframes(3), dtype="<i2")
    assert values.tolist() == [0, 16383, -16383]


@pytest.mark.skipif(shutil.which("afconvert") is None, reason="afconvert is macOS-only")
def test_decode_mp4_to_audio_files(tmp_path: Path) -> None:
    wav = make_wav(tmp_path / "in.wav")
    mp4 = make_mp4(tmp_path / "in.mp4", wav)
    wav_out = tmp_path / "out.wav"
    npy_out = tmp_path / "out.npy"
    pt.decode_media(mp4, wav_out, npy_out)
    audio = np.load(npy_out)
    assert audio.dtype == np.float32
    assert audio.ndim == 1
    assert len(audio) > 1000
    with wave.open(str(wav_out), "rb") as out:
        assert out.getframerate() == 16000
        assert out.getnchannels() == 1


# --------------------------------------------------------------------------
# request size gate
# --------------------------------------------------------------------------


def test_size_gate_counts_the_serialized_body() -> None:
    audio = b"\x00" * 19_200_044  # ten minutes of 16 kHz mono PCM16
    body = pt.build_gemini_body(audio, prompt="x")
    assert len(body) > 25_000_000
    assert not pt.request_fits_inline(len(body))


def test_size_gate_boundary_is_exact() -> None:
    cap = pt.GEMINI_MAX_REQUEST_BYTES
    assert pt.request_fits_inline(cap - pt.GEMINI_HEADROOM_BYTES)
    assert not pt.request_fits_inline(cap - pt.GEMINI_HEADROOM_BYTES + 1)


def test_build_gemini_body_carries_base64_wav() -> None:
    body = pt.build_gemini_body(b"RIFFxxxx", prompt="transcribe")
    request = json.loads(body)
    parts = request["contents"][0]["parts"]
    assert parts[0]["text"] == "transcribe"
    assert parts[1]["inline_data"]["mime_type"] == "audio/wav"
    assert parts[1]["inline_data"]["data"] == "UklGRnh4eHg="


# --------------------------------------------------------------------------
# Gemini response handling
# --------------------------------------------------------------------------


def test_parse_gemini_response_reads_transcript_and_translation() -> None:
    result = pt.parse_gemini_response(
        gemini_payload("es", "Speaker 1: Hola.", "Speaker 1: Hello.")
    )
    assert result == {
        "language": "es",
        "transcript": "Speaker 1: Hola.",
        "translation_en": "Speaker 1: Hello.",
    }


def test_parse_gemini_response_accepts_fenced_json() -> None:
    text = '```json\n{"language": "en", "transcript": "Hi.", "translation_en": null}\n```'
    payload = {
        "candidates": [
            {"finishReason": "STOP", "content": {"parts": [{"text": text}]}}
        ]
    }
    assert pt.parse_gemini_response(payload)["language"] == "en"


def test_max_tokens_is_an_error() -> None:
    payload = {
        "candidates": [
            {
                "finishReason": "MAX_TOKENS",
                "content": {
                    "parts": [
                        {"text": '{"language": "en", "transcript": "cut off"}'}
                    ]
                },
            }
        ]
    }
    with pytest.raises(pt.PodcastError, match="MAX_TOKENS"):
        pt.parse_gemini_response(payload)


def test_blocked_prompt_is_an_error() -> None:
    payload = {"promptFeedback": {"blockReason": "SAFETY"}}
    with pytest.raises(pt.PodcastError, match="SAFETY"):
        pt.parse_gemini_response(payload)


def test_unparseable_gemini_text_is_an_error() -> None:
    payload = {
        "candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": "nope"}]}}]
    }
    with pytest.raises(pt.PodcastError):
        pt.parse_gemini_response(payload)


def text_payload(text: str) -> dict:
    return {
        "candidates": [
            {"finishReason": "STOP", "content": {"parts": [{"text": text}]}}
        ]
    }


@pytest.mark.parametrize(
    "structure",
    [
        [],
        ["a transcript"],
        {"language": "en", "transcript": ["a", "list"], "translation_en": None},
        {"language": 5, "transcript": "Hi", "translation_en": None},
        {"language": None, "transcript": "Hi", "translation_en": None},
        {"language": "en", "transcript": "", "translation_en": None},
        {"language": "en", "transcript": "Hi", "translation_en": False},
        {"language": "en", "transcript": "Hi", "translation_en": 1},
    ],
)
def test_parse_gemini_response_rejects_wrong_json_shapes(structure: object) -> None:
    with pytest.raises(pt.PodcastError):
        pt.parse_gemini_response(text_payload(json.dumps(structure)))


def test_parse_gemini_response_rejects_a_non_object_payload() -> None:
    with pytest.raises(pt.PodcastError):
        pt.parse_gemini_response([])


@pytest.mark.parametrize(
    "payload",
    [
        {"candidates": "nope"},
        {"candidates": [None]},
        {"candidates": [{"finishReason": "STOP", "content": {"parts": [None]}}]},
        {"promptFeedback": "SAFETY"},
        {"candidates": [{"finishReason": [], "content": {"parts": [{"text": "x"}]}}]},
        {"candidates": [{"finishReason": {}, "content": {"parts": [{"text": "x"}]}}]},
        {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": None}]}}]},
        {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": []}]}}]},
        {"candidates": [{"finishReason": "STOP", "content": {"parts": [{"text": 5}]}}]},
    ],
)
def test_parse_gemini_response_rejects_malformed_envelopes(payload: dict) -> None:
    with pytest.raises(pt.PodcastError):
        pt.parse_gemini_response(payload)


def test_call_gemini_wraps_malformed_json(gemini_stub) -> None:
    handler, url = gemini_stub
    handler.responses.append((200, b"not json"))
    with pytest.raises(pt.PodcastError, match="decode"):
        pt.call_gemini(b"{}", "key", "model", url, 5)


def test_call_gemini_wraps_invalid_utf8(gemini_stub) -> None:
    handler, url = gemini_stub
    handler.responses.append((200, b"\xff\xfe"))
    with pytest.raises(pt.PodcastError, match="decode"):
        pt.call_gemini(b"{}", "key", "model", url, 5)


def test_call_gemini_wraps_incomplete_http_read(gemini_stub) -> None:
    handler, url = gemini_stub
    handler.truncate = True
    handler.responses.append((200, b'{"candidates": []}'))
    with pytest.raises(pt.PodcastError, match="Gemini request failed"):
        pt.call_gemini(b"{}", "key", "model", url, 5)


# --------------------------------------------------------------------------
# transcript header
# --------------------------------------------------------------------------


def test_write_transcripts_does_not_write_a_partial_result(tmp_path: Path) -> None:
    out = tmp_path / "out"
    out.mkdir()
    with pytest.raises(pt.PodcastError, match="translation"):
        pt.write_transcripts(
            out,
            {"language": "es", "transcript": "Hola.", "translation_en": None},
            route="gemini:test",
            source="https://example.com",
        )
    assert not (out / "transcript.txt").exists()


def test_format_transcript_writes_header_and_body() -> None:
    text = pt.format_transcript(
        "Speaker 1: Hola.",
        language="es",
        route="gemini:gemini-3.8-flash",
        source="https://example.com/ep5",
    )
    header, body = text.split("\n\n", 1)
    assert "# language: es" in header
    assert "# route: gemini:gemini-3.8-flash" in header
    assert "# source: https://example.com/ep5" in header
    assert "# generated: " in header
    assert body == "Speaker 1: Hola.\n"


# --------------------------------------------------------------------------
# whisper worker
# --------------------------------------------------------------------------


def run_worker_process(
    tmp_path: Path,
    language: str,
    allow_translate: bool,
    model: str = "tiny",
    forbid_transcribe: bool = False,
    multilingual: bool = True,
    turbo_dims: bool = False,
) -> subprocess.CompletedProcess:
    fake_dir = tmp_path / "fake"
    fake_dir.mkdir(exist_ok=True)
    if forbid_transcribe:
        (fake_dir / "whisper.py").write_text(
            "def load_model(name):\n"
            "    raise AssertionError('the model must not load')\n"
        )
    else:
        layers = "32, 4" if turbo_dims else "24, 24"
        (fake_dir / "whisper.py").write_text(
            "import os\n"
            "class Dims:\n"
            f"    n_audio_layer, n_text_layer = {layers}\n"
            "class Model:\n"
            f"    is_multilingual = {multilingual}\n"
            "    dims = Dims()\n"
            "    def transcribe(self, audio, fp16=False, task='transcribe'):\n"
            "        if not self.is_multilingual:\n"
            "            raise AssertionError('transcribe must not run')\n"
            "        if task == 'translate':\n"
            "            assert os.environ.get('FAKE_ALLOW_TRANSLATE') == '1', 'translate pass not expected'\n"
            "            return {'text': 'Hello.'}\n"
            "        return {'language': os.environ['FAKE_LANG'], 'text': 'Hola.'}\n"
            "def load_model(name):\n"
            "    return Model()\n"
        )
    npy = tmp_path / "audio.npy"
    np.save(npy, np.zeros(16000, dtype=np.float32))
    out = tmp_path / "whisper.json"
    env = dict(os.environ)
    env["PYTHONPATH"] = str(fake_dir)
    env["FAKE_LANG"] = language
    env["WHISPER_MODEL"] = model
    if allow_translate:
        env["FAKE_ALLOW_TRANSLATE"] = "1"
    return subprocess.run(
        [sys.executable, str(WORKER), str(npy), str(out)],
        env=env,
        capture_output=True,
        text=True,
    )


def run_worker(tmp_path: Path, language: str, allow_translate: bool) -> dict:
    result = run_worker_process(tmp_path, language, allow_translate)
    assert result.returncode == 0, result.stderr
    return json.loads((tmp_path / "whisper.json").read_text())


def test_whisper_worker_translates_non_english(tmp_path: Path) -> None:
    assert run_worker(tmp_path, "es", allow_translate=True) == {
        "language": "es",
        "transcript": "Hola.",
        "translation_en": "Hello.",
    }


def test_whisper_worker_does_not_translate_english(tmp_path: Path) -> None:
    assert run_worker(tmp_path, "en", allow_translate=False) == {
        "language": "en",
        "transcript": "Hola.",
        "translation_en": None,
    }


@pytest.mark.parametrize("model", ["turbo"])
def test_whisper_worker_rejects_models_that_cannot_translate(
    tmp_path: Path, model: str
) -> None:
    result = run_worker_process(tmp_path, "es", allow_translate=True, model=model)
    assert result.returncode != 0
    assert model in result.stderr or "cannot translate" in result.stderr


def test_whisper_worker_rejects_english_only_models_before_transcription(
    tmp_path: Path,
) -> None:
    result = run_worker_process(
        tmp_path, "es", allow_translate=True, model="medium.en", forbid_transcribe=True
    )
    assert result.returncode != 0
    assert "English-only" in result.stderr
    assert "the model must not load" not in result.stderr


@pytest.mark.parametrize(
    "model", ["/cache/medium.en.pt", "/tmp/renamed-checkpoint.pt"]
)
def test_whisper_worker_rejects_english_only_checkpoints(
    tmp_path: Path, model: str
) -> None:
    result = run_worker_process(
        tmp_path, "es", allow_translate=True, model=model, multilingual=False
    )
    assert result.returncode != 0
    assert "English-only" in result.stderr
    assert "transcribe must not run" not in result.stderr


@pytest.mark.parametrize("model", ["/cache/asr.pt", "/tmp/renamed-model.pt"])
def test_whisper_worker_rejects_renamed_turbo_checkpoints(
    tmp_path: Path, model: str
) -> None:
    result = run_worker_process(
        tmp_path,
        "es",
        allow_translate=False,
        model=model,
        turbo_dims=True,
    )
    assert result.returncode != 0
    assert "cannot translate" in result.stderr
    assert "translate pass not expected" not in result.stderr


# --------------------------------------------------------------------------
# credentials
# --------------------------------------------------------------------------


def test_load_gemini_key_wraps_invalid_encoding(tmp_path: Path, monkeypatch) -> None:
    bad = tmp_path / "bad.env"
    bad.write_bytes(b"\xff\xfe")
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("GEMINI_ENV_FILE", str(bad))
    with pytest.raises(pt.PodcastError, match="GEMINI_ENV_FILE"):
        pt.load_gemini_key()


@pytest.mark.skipif(os.geteuid() == 0, reason="root can read any file")
def test_load_gemini_key_wraps_unreadable_file(tmp_path: Path, monkeypatch) -> None:
    unreadable = tmp_path / "unreadable.env"
    unreadable.write_text("GEMINI_API_KEY=x")
    unreadable.chmod(0)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setenv("GEMINI_ENV_FILE", str(unreadable))
    with pytest.raises(pt.PodcastError, match="GEMINI_ENV_FILE"):
        pt.load_gemini_key()


@pytest.mark.skipif(os.geteuid() == 0, reason="root can search any directory")
def test_load_gemini_key_wraps_inaccessible_parent(
    tmp_path: Path, monkeypatch
) -> None:
    locked = tmp_path / "locked"
    locked.mkdir()
    secret = locked / "key.env"
    secret.write_text("GEMINI_API_KEY=x")
    locked.chmod(0)
    try:
        monkeypatch.delenv("GEMINI_API_KEY", raising=False)
        monkeypatch.setenv("GEMINI_ENV_FILE", str(secret))
        with pytest.raises(pt.PodcastError, match="GEMINI_ENV_FILE"):
            pt.load_gemini_key()
    finally:
        locked.chmod(0o700)


# --------------------------------------------------------------------------
# end to end, with a fake VideoGrabber and a stub Gemini server
# --------------------------------------------------------------------------


def test_cli_gemini_route(tmp_path: Path, fake_tools, gemini_stub) -> None:
    handler, url = gemini_stub
    handler.responses.append((200, gemini_payload("en", "Speaker 1: Hello.", None)))
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr

    out = tmp_path / "podcasts" / "Test Title"
    assert (out / "Test Title.mp4").is_file()
    transcript = (out / "transcript.txt").read_text()
    assert "# language: en" in transcript
    assert "# route: gemini:gemini-test" in transcript
    assert "Speaker 1: Hello." in transcript
    assert not (out / "transcript_en.txt").exists()
    assert not (tmp_path / "tmp").exists() or not list((tmp_path / "tmp").iterdir())


def test_cli_falls_back_to_whisper_when_gemini_fails(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.append((500, {"error": {"message": "quota"}}))
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    assert Path(fake_tools["uvx_marker"]).exists()

    out = tmp_path / "podcasts" / "Test Title"
    transcript = (out / "transcript.txt").read_text()
    assert "# route: whisper:tiny" in transcript
    assert "gemini failed" in transcript
    assert "Hola mundo." in transcript
    english = (out / "transcript_en.txt").read_text()
    assert "Hello world." in english


def test_cli_oversized_request_uses_whisper_without_calling_gemini(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    env = base_env(tmp_path, fake_tools, url, GEMINI_MAX_REQUEST_BYTES="1000")
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    assert handler.requests == 0
    assert Path(fake_tools["uvx_marker"]).exists()
    out = tmp_path / "podcasts" / "Test Title"
    assert "# route: whisper:tiny" in (out / "transcript.txt").read_text()


def test_cli_uses_a_fresh_settings_suite_and_clears_it(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.extend(
        [
            (200, gemini_payload("en", "Speaker 1: Hello.", None)),
            (200, gemini_payload("en", "Speaker 1: Hello again.", None)),
        ]
    )
    suite_log = tmp_path / "suites.log"
    defaults_log = tmp_path / "defaults.log"
    env = base_env(
        tmp_path,
        fake_tools,
        url,
        SUITE_LOG=str(suite_log),
        DEFAULTS_LOG=str(defaults_log),
    )
    for _ in range(2):
        result = run_cli("https://example.com/ep5", env)
        assert result.returncode == 0, result.stderr
    suites = suite_log.read_text().split()
    assert len(suites) == 2
    assert suites[0] != suites[1]
    cleared = defaults_log.read_text()
    for suite in suites:
        assert f"defaults delete {suite}" in cleared


def test_cli_falls_back_when_gemini_body_is_malformed(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.append((200, b"not json"))
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    assert Path(fake_tools["uvx_marker"]).exists()
    transcript = (tmp_path / "podcasts" / "Test Title" / "transcript.txt").read_text()
    assert "# route: whisper:tiny" in transcript


@pytest.mark.skipif(shutil.which("defaults") is None, reason="macOS defaults required")
def test_clear_settings_suite_removes_the_domain() -> None:
    suite = f"com.local.videograbber.podcast-transcribe.test-{uuid.uuid4().hex[:8]}"
    try:
        subprocess.run(
            ["defaults", "write", suite, "nonMP4Policy", "keepOriginal"],
            check=True,
            capture_output=True,
        )
        key = ["defaults", "read", suite, "nonMP4Policy"]
        assert subprocess.run(key, capture_output=True).returncode == 0
        pt.clear_settings_suite(suite)
        assert subprocess.run(key, capture_output=True).returncode != 0
    finally:
        subprocess.run(["defaults", "delete", suite], capture_output=True)


def test_cli_clears_the_settings_suite_after_a_download_failure(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    _, url = gemini_stub
    suite_log = tmp_path / "suites.log"
    defaults_log = tmp_path / "defaults.log"
    env = base_env(
        tmp_path,
        fake_tools,
        url,
        FAKE_FAIL="1",
        SUITE_LOG=str(suite_log),
        DEFAULTS_LOG=str(defaults_log),
    )
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode != 0
    suites = suite_log.read_text().split()
    assert len(suites) == 1
    assert f"defaults delete {suites[0]}" in defaults_log.read_text()
    assert not (tmp_path / "podcasts").exists()


def test_cli_writes_no_transcripts_when_whisper_refuses(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.append((500, {"error": {"message": "quota"}}))
    env = base_env(tmp_path, fake_tools, url, FAKE_UVX_FAIL="1")
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode != 0
    assert "cannot translate" in result.stderr
    out = tmp_path / "podcasts" / "Test Title"
    assert (out / "Test Title.mp4").is_file()
    assert not (out / "transcript.txt").exists()
    assert not (out / "transcript_en.txt").exists()


def test_cli_falls_back_when_credentials_cannot_be_read(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    bad = tmp_path / "bad.env"
    bad.write_bytes(b"\xff\xfe")
    env = base_env(tmp_path, fake_tools, url, GEMINI_API_KEY="", GEMINI_ENV_FILE=str(bad))
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    assert handler.requests == 0
    assert Path(fake_tools["uvx_marker"]).exists()
    transcript = (tmp_path / "podcasts" / "Test Title" / "transcript.txt").read_text()
    assert "# route: whisper:tiny" in transcript
    assert "gemini failed" in transcript


def test_cli_falls_back_when_gemini_fields_are_malformed(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.append(
        (
            200,
            {
                "candidates": [
                    {
                        "finishReason": "STOP",
                        "content": {"parts": [{"text": None}]},
                    }
                ]
            },
        )
    )
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    transcript = (tmp_path / "podcasts" / "Test Title" / "transcript.txt").read_text()
    assert "# route: whisper:tiny" in transcript


def test_cli_falls_back_when_gemini_stream_is_truncated(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.truncate = True
    handler.responses.append((200, b'{"candidates": []}'))
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode == 0, result.stderr
    transcript = (tmp_path / "podcasts" / "Test Title" / "transcript.txt").read_text()
    assert "# route: whisper:tiny" in transcript


def test_cli_max_tokens_fails_without_writing_a_transcript(
    tmp_path: Path, fake_tools, gemini_stub
) -> None:
    handler, url = gemini_stub
    handler.responses.append(
        (
            200,
            {
                "candidates": [
                    {
                        "finishReason": "MAX_TOKENS",
                        "content": {"parts": [{"text": '{"language": "en", "transcript": "cut'}]},
                    }
                ]
            },
        )
    )
    env = base_env(tmp_path, fake_tools, url)
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode != 0
    assert "MAX_TOKENS" in result.stderr
    out = tmp_path / "podcasts" / "Test Title"
    assert (out / "Test Title.mp4").is_file()
    assert not (out / "transcript.txt").exists()


def test_cli_rejects_a_non_mp4_download(tmp_path: Path, fake_tools, gemini_stub) -> None:
    _, url = gemini_stub
    env = base_env(tmp_path, fake_tools, url, FAKE_EXT="webm")
    result = run_cli("https://example.com/ep5", env)
    assert result.returncode != 0
    assert "webm" in result.stderr
    assert not (tmp_path / "podcasts").exists() or not list((tmp_path / "podcasts").iterdir())


def test_self_test_passes() -> None:
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--self-test"],
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "PASS" in result.stdout


def test_shell_wrapper_delegates() -> None:
    result = subprocess.run(
        ["/bin/bash", str(WRAPPER), "--self-test"],
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "PASS" in result.stdout


def make_numpy_less_python(bin_dir: Path) -> Path:
    python = bin_dir / "python3"
    python.write_text(
        "#!/bin/bash\n"
        "if [ \"$1\" = \"-c\" ]; then exit 1; fi\n"
        "echo \"python $*\"\n"
    )
    python.chmod(0o755)
    return python


def test_wrapper_uses_uv_when_numpy_is_missing(tmp_path: Path) -> None:
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    make_numpy_less_python(bin_dir)
    project = tmp_path / "unrelated-project"
    project.mkdir()
    (project / "pyproject.toml").write_text(
        "[project]\nname = 'unrelated'\nversion = '0'\n"
        "dependencies = ['this-package-does-not-exist']\n"
    )
    uv_log = tmp_path / "uv.log"
    uv = bin_dir / "uv"
    uv.write_text(f"#!/bin/bash\necho \"uv $*\" >> {uv_log}\n")
    uv.chmod(0o755)
    env = dict(os.environ, PATH=f"{bin_dir}:/usr/bin:/bin", PODCAST_PYTHON=str(bin_dir / "python3"))
    result = subprocess.run(
        ["/bin/bash", str(WRAPPER), "--self-test"],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
        cwd=project,
    )
    assert result.returncode == 0, result.stderr
    log = uv_log.read_text()
    assert "--with numpy" in log
    assert "--no-project" in log
    assert str(SCRIPT) in log


def test_wrapper_reports_missing_numpy_and_uv(tmp_path: Path) -> None:
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    make_numpy_less_python(bin_dir)
    env = dict(os.environ, PATH=f"{bin_dir}:/usr/bin:/bin", PODCAST_PYTHON=str(bin_dir / "python3"))
    result = subprocess.run(
        ["/bin/bash", str(WRAPPER), "--self-test"],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert result.returncode != 0
    assert "NumPy" in result.stderr
    assert "uv" in result.stderr
