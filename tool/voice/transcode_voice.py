#!/usr/bin/env python3
"""Transcode the WAV voice library to compact MP3 assets in place.

The canonical voice assets live in the `assets` submodule under `voice/`.
They are shipped as 32 kHz mono CBR MP3 because MPEG-1 Layer III is the profile
the pure Dart decoder supports on every platform (MPEG-2 24 kHz is not), while
still cutting the library by roughly 8x. The app decodes the MP3 back to
24 kHz PCM, so the runtime mixing pipeline and its timing constants stay
unchanged.

Usage:
  python3 tool/voice/transcode_voice.py [--accent Global ...] [--force]
                                         [--remove-wav]

Without --accent every accent directory is converted. With --remove-wav the
source WAV is deleted after its MP3 validates; that is how the p2-voice-mp3
branch replaces the old library. Without the flag the WAVs stay in place (the
main branch keeps them until the 0.4.0 merge).
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SOURCE = REPO / "assets" / "voice"
DESTINATION = SOURCE
SAMPLE_RATE = 32_000
BITRATE = "40k"
# A 60 ms tolerance covers MP3 frame padding and the LAME gapless header.
DURATION_TOLERANCE = 0.06


def probe(path: Path) -> dict[str, object]:
    output = subprocess.run(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "stream=sample_rate,channels,duration,codec_name",
            "-of",
            "json",
            str(path),
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    streams = json.loads(output.stdout).get("streams") or []
    if not streams:
        raise RuntimeError(f"no audio stream in {path}")
    return streams[0]


def transcode(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-loglevel",
            "error",
            "-i",
            str(source),
            "-ac",
            "1",
            "-ar",
            str(SAMPLE_RATE),
            "-codec:a",
            "libmp3lame",
            "-b:a",
            BITRATE,
            # The LAME/Xing header carries the encoder delay/padding, which is
            # what keeps decoded clip lengths equal to the WAV source.
            "-write_xing",
            "1",
            str(destination),
        ],
        check=True,
    )


def validate(source: Path, destination: Path) -> None:
    original = probe(source)
    encoded = probe(destination)
    if encoded.get("codec_name") != "mp3":
        raise RuntimeError(f"{destination}: expected mp3, got {encoded}")
    if int(encoded.get("channels", 0)) != 1:
        raise RuntimeError(f"{destination}: expected mono, got {encoded}")
    if int(encoded.get("sample_rate", 0)) != SAMPLE_RATE:
        raise RuntimeError(f"{destination}: expected {SAMPLE_RATE} Hz, got {encoded}")
    source_duration = float(original.get("duration", 0))
    encoded_duration = float(encoded.get("duration", 0))
    if abs(source_duration - encoded_duration) > DURATION_TOLERANCE:
        raise RuntimeError(
            f"{destination}: duration {encoded_duration:.3f}s does not match "
            f"source {source_duration:.3f}s"
        )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--accent",
        action="append",
        choices=sorted(p.name for p in SOURCE.iterdir() if p.is_dir()),
        help="accent directory to convert (repeatable); default is all",
    )
    parser.add_argument("--force", action="store_true", help="rebuild existing files")
    parser.add_argument(
        "--remove-wav",
        action="store_true",
        help="delete each WAV after its MP3 validates (branch replacement)",
    )
    args = parser.parse_args()

    accents = args.accent or sorted(p.name for p in SOURCE.iterdir() if p.is_dir())
    if not accents:
        raise SystemExit(f"no accents under {SOURCE}")

    total_source = 0
    total_encoded = 0
    converted = 0
    for accent in accents:
        for source in sorted((SOURCE / accent).rglob("*.wav")):
            relative = source.relative_to(SOURCE).with_suffix(".mp3")
            destination = DESTINATION / relative
            total_source += source.stat().st_size
            if (
                destination.exists()
                and not args.force
                and destination.stat().st_mtime >= source.stat().st_mtime
            ):
                total_encoded += destination.stat().st_size
                if args.remove_wav:
                    validate(source, destination)
                    source.unlink()
                continue
            transcode(source, destination)
            validate(source, destination)
            total_encoded += destination.stat().st_size
            converted += 1
            if args.remove_wav:
                source.unlink()

    print(
        f"converted {converted} clip(s); "
        f"{total_source / 1024 / 1024:.2f} MiB -> "
        f"{total_encoded / 1024 / 1024:.2f} MiB"
    )
    if shutil.which("du") is not None:
        subprocess.run(["du", "-sh", str(DESTINATION)], check=False)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(f"command failed: {error}")
