# Podcast Transcribe — URL to transcript workflow

Status: **active — implemented 2026-11-18**. The workflow is
[`scripts/podcast-transcribe.sh`](../scripts/podcast-transcribe.sh). Unit tests
and simulated integration tests pass. A live Video Grabber download, a live
Gemini call, and a real whisper model run were **not** verified: this machine
has no VideoGrabber binary and no whisper model cache. See
[Implementation](#implementation).

## Problem

Turning a video or audio URL into a transcript currently takes a manual chain:
download with Video Grabber, convert the file to WAV, run a transcription tool,
write the text somewhere. Each step needs different knowledge (no ffmpeg on this
machine for decode, whisper needs PCM, Gemini needs base64) and none of it is
written down. This workflow automates the chain in one command.

## Goal

Input: a URL containing video or audio.

Output: a subfolder under `/Users/<user>/podcasts/` named after the media, containing
(the script defaults to `$HOME/podcasts`, or `PODCASTS_DIR` when set):

```
/Users/<user>/podcasts/<video-title>/
    <video-title>.mp4          the downloaded media
    transcript.txt             original language; speaker-labeled on the Gemini
                               route, plain turns on the whisper fallback
    transcript_en.txt          English translation (only if source is not English)
```

## Machine findings from the source session

These facts shape the design. Each was verified on this machine
(Apple M4 Pro, 48 GB RAM, macOS 26.x).

### Download: Video Grabber is scriptable today

The app at `/Users/<user>/work/dagacha/video-app` has a headless mode built for
exactly this (see its `Sources/VideoGrabber/App/HeadlessRunner.swift`):

```
VIDEOGRABBER_SETTINGS_SUITE=com.local.videograbber.podcast-transcribe \
  VideoGrabber --download <url> --to <dir> --mp4 convert
```

- Binary exists at `.build/release/VideoGrabber` (dist bundle also works).
- `--mp4 convert` is required for non-MP4 sources; without it the process
  waits for a human decision and the script hangs (documented in the source:
  "Without an answer this waits for a human who is not there").
- **`--mp4 convert` answers the question, it does not force conversion.**
  `DownloadItem.start` passes `Settings.nonMP4Policy` into `JobContext`.
  `MP4ConversionPlan.plan` returns `.none` for `keepOriginal`, so the item goes
  from merging to `.finished(webm)`. It never enters `.needsMP4Choice`, and
  `HeadlessRunner` never applies the flag. The exit code is still 0. The saved
  preference decides, not the command line. `lowerQualityMP4` also ignores the
  flag: it re-downloads instead of converting.
- So the run gets its own settings suite. `Settings.defaultDefaults` honours
  `VIDEOGRABBER_SETTINGS_SUITE` and falls back to `.standard` without it. An
  empty suite still receives the registered defaults, which include
  `nonMP4Policy = ask`. A non-MP4 source therefore always asks, and
  `--mp4 convert` always answers. The user's own preferences are neither read
  nor changed, and `--to` replaces the suite's default destination. The script
  adds a random suffix per run and deletes the domain afterwards, so a saved
  value in `com.local.videograbber.podcast-transcribe` cannot reach the run.
- Guard: the script checks that the `finished:` path ends in `.mp4` or `.m4v`
  before it decodes. Any other container stops the run with the path in the
  message, so a silent WebM never reaches the decode stage.
- On success it prints `finished: <path>` and exits 0. The script parses that
  line to learn the sanitized output filename — the app keeps the site's title
  (`OutputNaming.swift`), which is what we want the subfolder named after.
- Engine state verified this session: yt-dlp 2026.08.19 (pinned in
  `Resources/`), ffmpeg and node identified by the app's tool scan. The app's
  log confirms: `tools: yt-dlp 2026.08.19 · ffmpeg 9.0.2 · JS runtime node v26.11.1`.
- Note: `make build` currently fails in `MainView.swift`
  (`cannot find '$isDropTargeted' in scope`) — a pre-existing UI compile error,
  unrelated to this plan. The already-built binary in `.build/release/` is
  unaffected and works; `--self-test` passes ("ALL PASS", 141 assertions).

### Transcribe A: Gemini API (primary)

The working approach from the session, end to end:

1. Key: `~/.config/gemini/narration.env` exports `GEMINI_API_KEY`
   (`AQ.Ab8…` style key, works against the v1beta endpoint).
2. `gemini-2.5-flash` is **no longer available to new keys** — the API returns
   404 with "use models/gemini-3.8-flash". Use **`gemini-3.8-flash`**.
3. Audio is sent inline as base64 in a `generateContent` request:

```
POST https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent?key=…
{
  "contents": [{ "parts": [
    {"text": "<transcription + diarization instructions>"},
    {"inline_data": {"mime_type": "audio/wav", "data": "<base64>"}}
  ]}],
  "generationConfig": {"temperature": 0.1}
}
```

4. The diarization prompt that worked: name the expected speakers and their
   roles, tell the model to label by voice pitch/timbre, and forbid merging
   similar voices. First run without that merged two adults into one speaker;
   the three-speaker prompt fixed it.
5. Output is plain text, one turn per line (`Speaker: text`) — good enough as a
   final artifact, no post-processing needed.

Limits and fallbacks:

- The inline cap is **20 MB for the whole request**, not for the audio file:
  "For small audio files under 20MB total request size" (Gemini audio docs).
  The audio travels as base64 inside the JSON body, so it grows by 4/3 before
  the prompt and envelope are counted.
- 16 kHz mono PCM16 is 32,000 bytes/s. Base64 is about 42,667 bytes/s. The
  earlier "~10 minutes inline" note counted raw WAV bytes and was wrong: ten
  minutes is 19,200,044 bytes of WAV, and 25,600,060 bytes once encoded. It
  passes a raw-size check and still fails the API. Budgeting the 20 MB cap and
  about 2 KB of envelope leaves **a little over 7 minutes** of audio.
- The gate is the serialized request, not a duration guess. The script builds
  the body, then compares `len(body.encode("utf-8"))` with the cap, minus
  headroom. Over the cap → local whisper. This stays correct if the prompt
  grows.
- 90 s of 16 kHz mono WAV is 2.9 MB raw, about 3.8 MB encoded.
- Fallback: local whisper `medium` (already cached at `~/.cache/whisper/`,
  1.5 GB, runs fine on the M4 Pro). Slower and no speaker labels, but unlimited
  length and no API dependency.

### Transcribe B: local whisper (fallback)

The session's hard-won decode path, because **ffmpeg is not installed** on this
machine even though the Video Grabber log line above suggests otherwise — that
detection is inside the app's tool scan, which searches more locations than
`PATH` (its `ToolLocator.swift` also checks `/opt/homebrew/bin`, bundle
resources and the repository). For our own scripts, assume no ffmpeg:

```
# 1. decode to CAF PCM (afconvert is stock macOS)
afconvert -f caff -d LEI16@16000 -c 1 input.m4a audio.caf

# 2. parse CAF 'data' chunk in numpy, write standard RIFF WAV
#    (whisper cannot read CAF; a plain WAVE container avoids the
#    WAVE_FORMAT_EXTENSIBLE error that `afconvert -f WAVE` produces)
```

Whisper itself **requires the ffmpeg binary even for `.wav` input**
(`whisper/audio.py` shells out to it unconditionally), so the audio must be
passed as a numpy `float32` array at 16 kHz, not a file path:

```
uvx --from openai-whisper python -c "
import whisper, numpy as np
model = whisper.load_model('medium')
audio = np.load('audio.npy')                       # float32, 16 kHz
first = model.transcribe(audio, fp16=False)        # language auto-detected
if first['language'] != 'en':
    english = model.transcribe(audio, task='translate', fp16=False)
"
```

- `task` defaults to `transcribe`, which keeps the source language. Whisper
  has no diarization and no second output, so the English artifact needs a
  second pass: `task='translate'` translates to English only.
- `language` stays unset so the model detects it. The detected code goes in
  the transcript header and decides whether `transcript_en.txt` is written.
- The translate pass is a full second decode with the same loaded model, so it
  costs time but no extra memory. Its English is weaker than Gemini's
  translation; the file header says which route produced it.

Verified: 90 s clip transcribed in well under a minute on the M4 Pro.

### Why not other transcription routes

- **Bailian Token Plan ASR** (`qwen-audio-3.0-asr-flash`): both `sk-sp-` keys
  found on this machine were rejected `InvalidApiKey` by both regional endpoints
  (`ap-southeast-1`, `cn-beijing`) — expired or rotated subscriptions. Also,
  Token Plan does not support local-file upload; it needs a reachable HTTPS URL.
- **`bl speech recognize`**: same key problem, plus the local-upload restriction
  above (`Local-file temporary upload is supported only in cn-beijing,
  ap-southeast-1; "Token Plan" is not supported`).
- **pyannote diarization**: needs a HuggingFace token and a model download;
  Gemini's diarization already proved good enough in the session, so this stays
  out of scope unless quality proves insufficient.

## Workflow design

Single script: `scripts/podcast-transcribe.sh <url>`

```
1. slug the URL/title            → staging dir
2. VIDEOGRABBER_SETTINGS_SUITE=<scratch> VideoGrabber --download "$URL" --to "$STAGING" --mp4 convert
3. parse "finished: <path>"      → media file + title
4. assert the media file ends in .mp4/.m4v, else stop
5. mkdir -p "/Users/<user>/podcasts/$TITLE"
6. move media into the subfolder
7. afconvert → CAF → numpy → WAV   (16 kHz mono)
8. build the Gemini request
   if serialized body ≤ 20 MB: Gemini 3.8-flash
     diarized transcript (original language)
     + English translation if needed
   else: local whisper medium, no diarization
9. write transcript.txt; write transcript_en.txt when the source is not English
   (Gemini: same request. whisper: second task="translate" pass)
10. clean staging
```

Error handling:

- Download fails → print Video Grabber's own diagnostics (it prints engine
  output on failure), exit nonzero, leave nothing in `/Users/<user>/podcasts/`.
- Title collision → append `-2`, `-3`, … to the subfolder.
- Media with no audio stream → skip transcription with a clear message
  (Video Grabber can download video-only clips).
- Gemini error/timeout → automatic fallback to local whisper, noted in the
  transcript file header.
- Gemini `finishReason: MAX_TOKENS` → the transcript would be cut off. Fail with
  the reason instead of writing a partial file; the fallback route has no output
  limit.

## Open questions (resolved for v1)

The implementation uses the proposed default in each case: plain title,
translation only when non-English, whisper fallback above the inline limit, and
a plain script with no DSH skill.

1. **Subfolder naming** — plain title, or date-prefixed (`2026-11-18 Title/`)?
   Date prefix sorts chronologically; plain title sorts alphabetically and
   matches how the media is already named.
2. **Translation always or only when non-English?** Plan: only when needed, to
   keep the folder clean for English sources.
3. **Long media** — chunk-and-concat for Gemini, or always fall back to whisper
   above the inline limit? Chunking loses cross-chunk speaker consistency; the
   fallback is simpler. Plan: fallback first, chunking only if long podcasts
   turn out to be a common case.
4. **Invocation style** — plain script (chosen for v1), or a DSH skill so the
   agent can be asked in chat ("transcribe this URL")? The script is the
   primitive either way; the skill is a thin wrapper.

## Implementation

Run:

```
scripts/podcast-transcribe.sh <url>
scripts/podcast-transcribe.sh --self-test
python3 -m pytest scripts/tests/test_podcast_transcribe.py -q
```

Files:

- [`scripts/podcast-transcribe.sh`](../scripts/podcast-transcribe.sh) — entrypoint.
- [`scripts/podcast_transcribe.py`](../scripts/podcast_transcribe.py) — download,
  guard, decode, routing, Gemini and whisper calls, output.
- [`scripts/_whisper_worker.py`](../scripts/_whisper_worker.py) — whisper pass
  inside the `uvx` environment.
- [`scripts/tests/test_podcast_transcribe.py`](../scripts/tests/test_podcast_transcribe.py)
  — 70 tests.

Requirements: macOS with `afconvert`; Python 3 with NumPy; `uv`/`uvx` for the
whisper fallback. The wrapper uses `PODCAST_PYTHON` when set, else `python3`. If
that interpreter has no NumPy, the wrapper runs the script through
`uv run --no-project --with numpy`. The `--no-project` flag keeps the caller's
project and lockfile out of the command. Without both NumPy and `uv`, it exits
with an install message.

Machine-specific values are environment variables with the plan's values as
defaults: `PODCASTS_DIR` (`$HOME/podcasts`), `VIDEOGRABBER_BIN`,
`GEMINI_API_KEY` or `GEMINI_ENV_FILE`
(`~/.config/gemini/narration.env`), `GEMINI_MODEL` (`gemini-3.8-flash`),
`GEMINI_MAX_REQUEST_BYTES` (20,000,000), `WHISPER_MODEL` (`medium`), and
`PODCAST_SPEAKER_HINTS` (empty).

The Gemini response is one JSON object with `language`, `transcript`, and
`translation_en`. The plan's plain-text output could not carry the translation in
the same request without a delimiter. The script asks Gemini for
`responseMimeType: application/json` and validates the object: the payload and
the inner object must be objects, `language` and `transcript` must be non-empty
strings, and `translation_en` must be a string or null. A malformed body or a
schema violation is a Gemini error, so it falls back to whisper. A non-English
source with no translation is an error, and no partial transcript is written.

The whisper fallback uses `medium` by default. Whisper forces English for
non-multilingual models, so the worker rejects `.en` names before transcription
and checks `model.is_multilingual` after loading a checkpoint path or a renamed
file. This workflow detects language automatically. Whisper documents that
`turbo` cannot translate, so the worker stops when a non-English source needs a
translation and the model is `turbo`. A checkpoint path can hide the turbo
name, so the worker also rejects an architecture with 32 encoder layers and 4
decoder layers. A `GEMINI_ENV_FILE` that cannot be probed, read, or decoded is
a Gemini error, so the run falls back to whisper.

Verified 2026-11-18 by the test suite: slug and collision handling, `finished:`
parsing, container guard, CAF sample extraction, the standard-RIFF WAV writer,
the encoded-size gate, `MAX_TOKENS`, blocked prompts, JSON schema rejection,
malformed HTTP bodies (including incomplete reads), malformed response
envelopes and field types, unreadable or inaccessible credential files,
per-run settings suites
(including cleanup after a failed download), NumPy provisioning with
`uv --no-project`, whisper's English-only rejection by name and by loaded
capability, renamed-turbo rejection by architecture, its second `translate`
pass, and thirteen CLI runs with a fake VideoGrabber and a stub Gemini server. Not verified: a live Video Grabber
download, a live Gemini call, and a real whisper model run.

## Verification plan

- `podcast-transcribe.sh --self-test`: slug sanitization, title-collision
  handling, `finished:` line parsing, WAV header writer.
- Container guard: a `finished:` path ending in `.webm` stops the run with a
  nonzero exit and no decode. The settings test proves that two runs use
  different suites and delete each one, so no saved policy can survive.
- Size gate: synthetic requests at the encoded boundary. One just under the cap
  routes to Gemini, one just over routes to whisper. The check counts the
  serialized body, so a raw-WAV-sized request must not pass.
- One live run against a short public clip (Video Grabber's own live-test URL)
  asserting: subfolder created, media moved, transcript non-empty, no staging
  leftovers.
- Fallback path tested by pointing `GEMINI_API_KEY` at an invalid value and
  confirming the whisper path produces a transcript.
- Truncation: a stubbed `MAX_TOKENS` response must fail the run, not write a
  short transcript.
- Translation: run a non-English clip through the fallback and check both
  `transcript.txt` (source language) and `transcript_en.txt` (English). A
  non-empty file alone does not prove translation happened.
- Decode path: from a real MP4 to the `.npy` array, checking CAF sample
  extraction and PCM16-to-float normalization, then one whisper call.
