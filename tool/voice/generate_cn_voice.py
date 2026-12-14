#!/usr/bin/env python3
"""Generate the CN accent WAV library with TTSMaker.

The voice library keeps only transcoded MP3s, so the Chinese accent has to be
rebuilt from its TTS inputs before `transcode_voice.py` can turn it into the
shipped clips. This script pins the exact text whitelist from
`docs/research/v0.5.0-chinese-accent-tts-texts.md`, so a regeneration never
depends on manual copy and paste, and post-processes every download:

  * trim the leading/trailing silence TTSMaker pads to about 1.8 s;
  * align the mean level to the existing library (about -18 dBFS) while
    keeping the peak at or below -1 dBFS;
  * reject empty, clipped or duplicated clips.

Usage:
  python3 tool/voice/generate_cn_voice.py [--force] [--only ICAO/X ...]

Then transcode the WAVs into the shipped MP3s:

  python3 tool/voice/transcode_voice.py --accent CN --remove-wav
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import sys
import tempfile
import time
import urllib.error
import urllib.request
import wave
from array import array
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
DESTINATION = REPO / "assets" / "voice" / "CN"

API_ROOT = "https://api.ttsmaker.cn/v1"
TOKEN = "ttsmaker_demo_token"
# Fei 阿飞, a Mandarin male voice: a native speaker reading the English words
# carries the Chinese accent this pack is for.
VOICE_ID = "1508"
# create-tts-order is limited to one request per second.
ORDER_INTERVAL_SECONDS = 1.1
MAX_ATTEMPTS = 4

SAMPLE_RATE = 24_000
SILENCE_DB = -45.0
TRIM_BLOCK_SECONDS = 0.01
TRIM_PAD_SECONDS = 0.015
TARGET_MEAN_DB = -18.0
PEAK_CEILING_DB = -1.0
MIN_SECONDS = 0.15
MAX_SECONDS = 3.0
RMS_FLOOR_DB = -40.0

# (category, file stem, TTS input). Digits are spelled out because voice 1508
# reads a bare "59" as the Chinese "五十九".
CLIPS: tuple[tuple[str, str, str], ...] = (
    ("Common", "59", "fifty nine"),
    ("Common", "5_9", "five nine"),
    ("Common", "Again", "Again"),
    ("Common", "NR", "What is my number?"),
    ("Common", "ONE_MORE_TIME", "One more time"),
    ("Common", "PORTABLE", "Portable"),
    ("Common", "ROGER_YOU_ARE_59", "Roger, you are fifty nine"),
    ("Common", "slash", "Slash"),
    ("ICAO", "A", "Alpha"),
    ("ICAO", "B", "Bravo"),
    ("ICAO", "C", "Charlie"),
    ("ICAO", "D", "Delta"),
    ("ICAO", "E", "Echo"),
    ("ICAO", "F", "Foxtrot"),
    ("ICAO", "G", "Golf"),
    ("ICAO", "H", "Hotel"),
    ("ICAO", "I", "India"),
    ("ICAO", "J", "Juliet"),
    ("ICAO", "K", "Kilo"),
    ("ICAO", "L", "Lima"),
    ("ICAO", "M", "Mike"),
    ("ICAO", "N", "November"),
    ("ICAO", "O", "Oscar"),
    ("ICAO", "P", "Papa"),
    ("ICAO", "Q", "Quebec"),
    ("ICAO", "R", "Romeo"),
    ("ICAO", "S", "Sierra"),
    ("ICAO", "T", "Tango"),
    ("ICAO", "U", "Uniform"),
    ("ICAO", "V", "Victor"),
    ("ICAO", "W", "Whiskey"),
    ("ICAO", "X", "X-ray"),
    ("ICAO", "Y", "Yankee"),
    ("ICAO", "Z", "Zulu"),
    ("Location", "A", "America"),
    ("Location", "B", "Boston"),
    ("Location", "C", "Canada"),
    ("Location", "D", "Denmark"),
    ("Location", "E", "England"),
    ("Location", "F", "Florida"),
    ("Location", "G", "Germany"),
    ("Location", "H", "Honolulu"),
    ("Location", "I", "Italy"),
    ("Location", "J", "Japan"),
    ("Location", "K", "Kentucky"),
    ("Location", "L", "London"),
    ("Location", "M", "Mexico"),
    ("Location", "N", "Norway"),
    ("Location", "O", "Ontario"),
    ("Location", "P", "Paraguay"),
    ("Location", "Q", "Queen"),
    ("Location", "R", "Radio"),
    ("Location", "S", "Sugar"),
    ("Location", "T", "Tokyo"),
    ("Location", "U", "United"),
    ("Location", "V", "Victoria"),
    ("Location", "W", "Washington"),
    ("Location", "X", "X-ray"),
    ("Location", "Y", "Yokohama"),
    ("Location", "Z", "Zanzibar"),
    ("Alphabet", "D", "David"),
    ("Alphabet", "E", "Egypt"),
    ("Alphabet", "G", "Guatemala"),
    ("Alphabet", "H", "Henry"),
    ("Alphabet", "K", "Kilowatt"),
    ("Alphabet", "O", "Ocean"),
    ("Alphabet", "P", "Pacific"),
    ("Alphabet", "S", "Santiago"),
    ("Alphabet", "T", "Texas"),
    ("Number", "0", "zero"),
    ("Number", "1", "one"),
    ("Number", "2", "two"),
    ("Number", "3", "three"),
    ("Number", "4", "four"),
    ("Number", "5", "five"),
    ("Number", "6", "six"),
    ("Number", "7", "seven"),
    ("Number", "8", "eight"),
    ("Number", "9", "nine"),
    ("Number", "10", "ten"),
    ("Number", "11", "eleven"),
    ("Number", "12", "twelve"),
    ("Number", "13", "thirteen"),
    ("Number", "14", "fourteen"),
    ("Number", "15", "fifteen"),
    ("Number", "16", "sixteen"),
    ("Number", "17", "seventeen"),
    ("Number", "18", "eighteen"),
    ("Number", "19", "nineteen"),
    ("Number", "20", "twenty"),
    ("Number", "30", "thirty"),
    ("Number", "40", "forty"),
    ("Number", "50", "fifty"),
    ("Number", "60", "sixty"),
    ("Number", "70", "seventy"),
    ("Number", "80", "eighty"),
    ("Number", "90", "ninety"),
    ("Number", "hundred", "hundred"),
    ("Number", "thousand", "thousand"),
)


class ApiError(RuntimeError):
    def __init__(self, code: str, details: str) -> None:
        super().__init__(f"{code}: {details}")
        self.code = code


def _request(path: str, payload: dict[str, object]) -> dict[str, object]:
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = urllib.request.Request(
        f"{API_ROOT}/{path}",
        data=body,
        headers={"Content-Type": "application/json; charset=utf-8"},
    )
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            decoded = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        raise ApiError("HTTP_ERROR", str(error)) from error
    if not isinstance(decoded, dict) or decoded.get("status") != "success":
        if isinstance(decoded, dict):
            raise ApiError(
                str(decoded.get("error_code", "UNKNOWN")),
                str(decoded.get("error_details", decoded)),
            )
        raise ApiError("UNKNOWN", str(decoded))
    return decoded


def token_status() -> dict[str, int]:
    return _request("get-token-status", {"token": TOKEN})["token_status"]


def synthesize(text: str, destination: Path) -> None:
    """Renders [text] into [destination], retrying transient failures."""
    candidate = text
    last_error: Exception | None = None
    for attempt in range(MAX_ATTEMPTS):
        try:
            response = _request(
                "create-tts-order",
                {
                    "token": TOKEN,
                    "text": candidate,
                    "voice_id": VOICE_ID,
                    "audio_format": "wav",
                    "audio_speed": "1.0",
                    "audio_volume": "0",
                    "text_paragraph_pause_time": "0",
                },
            )
            if response.get("audio_file_type") != "wav":
                raise ApiError(
                    "AUDIO_FORMAT_ERROR",
                    f"expected wav, got {response.get('audio_file_type')}",
                )
            with urllib.request.urlopen(
                str(response["audio_file_url"]), timeout=120
            ) as audio:
                destination.write_bytes(audio.read())
            return
        except (ApiError, OSError, KeyError) as error:
            last_error = error
            # A generation error can come from the sentence splitter; a period
            # gives the next attempt a clean break without changing the words.
            if (
                isinstance(error, ApiError)
                and error.code == "TTS_GENERATION_ERROR"
                and not candidate.endswith(".")
            ):
                candidate = text + "."
            time.sleep(ORDER_INTERVAL_SECONDS * (attempt + 1))
    raise RuntimeError(f"cannot synthesise {text!r}: {last_error}")


def _read_pcm(path: Path) -> array:
    with wave.open(str(path), "rb") as reader:
        if reader.getnchannels() != 1:
            raise RuntimeError(f"{path}: expected mono, got {reader.getnchannels()}")
        if reader.getsampwidth() != 2:
            raise RuntimeError(
                f"{path}: expected 16-bit, got {reader.getsampwidth() * 8}"
            )
        if reader.getframerate() != SAMPLE_RATE:
            raise RuntimeError(
                f"{path}: expected {SAMPLE_RATE} Hz, got {reader.getframerate()}"
            )
        samples = array("h", reader.readframes(reader.getnframes()))
    if sys.byteorder == "big":
        samples.byteswap()
    return samples


def _write_pcm(path: Path, samples: array) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if sys.byteorder == "big":
        samples = array("h", samples)
        samples.byteswap()
    with wave.open(str(path), "wb") as writer:
        writer.setnchannels(1)
        writer.setsampwidth(2)
        writer.setframerate(SAMPLE_RATE)
        writer.writeframes(samples.tobytes())


def _trim(samples: array) -> array:
    threshold = max(1, int(round(32767 * 10 ** (SILENCE_DB / 20))))
    block = max(1, int(SAMPLE_RATE * TRIM_BLOCK_SECONDS))
    loud_blocks = [
        any(abs(sample) >= threshold for sample in samples[offset : offset + block])
        for offset in range(0, len(samples), block)
    ]
    if not any(loud_blocks):
        return array("h")
    first = loud_blocks.index(True)
    last = len(loud_blocks) - 1 - loud_blocks[::-1].index(True)
    start = first * block
    end = min(len(samples), (last + 1) * block)
    while start < end and abs(samples[start]) < threshold:
        start += 1
    while end > start and abs(samples[end - 1]) < threshold:
        end -= 1
    pad = int(SAMPLE_RATE * TRIM_PAD_SECONDS)
    return samples[max(0, start - pad) : min(len(samples), end + pad)]


def _normalise(samples: array) -> array:
    peak = max(max(samples), -min(samples))
    rms = math.sqrt(sum(sample * sample for sample in samples) / len(samples))
    if peak == 0 or rms == 0:
        return samples
    target_rms = 32767 * 10 ** (TARGET_MEAN_DB / 20)
    gain = target_rms / rms
    ceiling = 32767 * 10 ** (PEAK_CEILING_DB / 20)
    if peak * gain > ceiling:
        gain = ceiling / peak
    return array(
        "h",
        (max(-32768, min(32767, int(round(sample * gain)))) for sample in samples),
    )


def _measure(samples: array) -> tuple[float, float, float]:
    duration = len(samples) / SAMPLE_RATE
    rms = math.sqrt(sum(sample * sample for sample in samples) / len(samples))
    peak = max(max(samples), -min(samples))
    return (
        duration,
        20 * math.log10(rms / 32767) if rms else -math.inf,
        20 * math.log10(peak / 32767) if peak else -math.inf,
    )


def _pcm_hash(samples: array) -> str:
    digest = hashlib.sha256()
    digest.update(samples.tobytes())
    return digest.hexdigest()


def process(source: Path, label: str) -> array:
    samples = _normalise(_trim(_read_pcm(source)))
    if not samples:
        raise RuntimeError(f"{label}: no audio after trimming silence")
    duration, mean_db, peak_db = _measure(samples)
    if not MIN_SECONDS <= duration <= MAX_SECONDS:
        raise RuntimeError(
            f"{label}: duration {duration:.3f}s is outside {MIN_SECONDS}-{MAX_SECONDS}s"
        )
    if mean_db < RMS_FLOOR_DB:
        raise RuntimeError(
            f"{label}: mean level {mean_db:.1f} dB is below {RMS_FLOOR_DB} dB"
        )
    if peak_db > PEAK_CEILING_DB + 0.1:
        raise RuntimeError(
            f"{label}: peak {peak_db:.1f} dB exceeds {PEAK_CEILING_DB} dB"
        )
    return samples


def existing_hashes(category: str) -> dict[str, str]:
    hashes: dict[str, str] = {}
    directory = DESTINATION / category
    if not directory.is_dir():
        return hashes
    for path in sorted(directory.glob("*.wav")):
        try:
            hashes.setdefault(_pcm_hash(_read_pcm(path)), path.stem)
        except (RuntimeError, wave.Error):
            continue
    return hashes


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--force", action="store_true", help="regenerate existing clips"
    )
    parser.add_argument(
        "--only",
        action="append",
        metavar="CATEGORY/STEM",
        help="generate only the given clip (repeatable)",
    )
    args = parser.parse_args()

    selected = set(args.only or [])
    pending = [
        clip
        for clip in CLIPS
        if (not selected or f"{clip[0]}/{clip[1]}" in selected)
        and (args.force or not (DESTINATION / clip[0] / f"{clip[1]}.wav").exists())
    ]
    if not pending:
        print("all clips already exist; use --force to regenerate")
        return

    required = sum(len(text) for _, _, text in pending)
    status = token_status()
    available = int(status["current_cycle_characters_available"])
    print(f"quota: {available} characters available, {required} required")
    if available < required:
        raise SystemExit(
            "not enough TTSMaker characters left; retry after the quota reset"
        )

    hashes = {category: existing_hashes(category) for category in {c[0] for c in CLIPS}}
    failures: list[str] = []
    with tempfile.TemporaryDirectory() as scratch:
        download = Path(scratch) / "download.wav"
        for index, (category, stem, text) in enumerate(pending):
            label = f"{category}/{stem}"
            try:
                download.unlink(missing_ok=True)
                synthesize(text, download)
                samples = process(download, label)
                digest = _pcm_hash(samples)
                clash = hashes[category].get(digest)
                if clash is not None and clash != stem:
                    raise RuntimeError(
                        f"{label}: duplicates the PCM of {category}/{clash}"
                    )
                _write_pcm(DESTINATION / category / f"{stem}.wav", samples)
                hashes[category][digest] = stem
                duration, mean_db, peak_db = _measure(samples)
                print(
                    f"[{index + 1}/{len(pending)}] {label} "
                    f"{duration:.2f}s mean {mean_db:.1f} dB peak {peak_db:.1f} dB"
                )
            except (RuntimeError, ApiError, OSError, wave.Error) as error:
                failures.append(label)
                print(f"[{index + 1}/{len(pending)}] {label} failed: {error}")
            if index + 1 < len(pending):
                time.sleep(ORDER_INTERVAL_SECONDS)

    if failures:
        raise SystemExit(f"{len(failures)} clip(s) failed: {', '.join(failures)}")


if __name__ == "__main__":
    main()
