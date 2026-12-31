#!/usr/bin/env python3
"""Run the Phase 0 local recording experiment.

Only standard-library modules and numpy are used here. ASR is an explicit
external command, allowing the experiment to use a locally installed engine.
"""

from __future__ import annotations

import argparse
import json
import shlex
import subprocess
import wave
from pathlib import Path

import numpy as np


RATE = 16_000
FRAME = RATE // 10  # 100 ms


def ffmpeg_normalize(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-i", str(source),
         "-ac", "1", "-ar", str(RATE), "-sample_fmt", "s16", str(destination)],
        check=True,
    )


def read_wav(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as handle:
        if handle.getnchannels() != 1 or handle.getsampwidth() != 2 or handle.getframerate() != RATE:
            raise ValueError(f"{path} is not normalized PCM16 mono {RATE} Hz")
        return np.frombuffer(handle.readframes(handle.getnframes()), dtype="<i2").astype(np.float32)


def write_wav(path: Path, samples: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    values = np.clip(samples, -32768, 32767).astype("<i2")
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(values.tobytes())


def envelope(samples: np.ndarray) -> np.ndarray:
    count = len(samples) // FRAME
    if count == 0:
        return np.empty(0)
    chunks = samples[: count * FRAME].reshape(count, FRAME)
    return np.sqrt(np.mean(chunks * chunks, axis=1) + 1.0)


def best_offset(reference: np.ndarray, candidate: np.ndarray) -> int:
    """Return candidate-minus-reference offset in 100 ms frames."""
    a, b = envelope(reference), envelope(candidate)
    size = min(len(a), len(b))
    if size < 3:
        return 0
    a, b = a[:size] - np.mean(a[:size]), b[:size] - np.mean(b[:size])
    correlation = np.correlate(b, a, mode="full")
    return int(np.argmax(correlation) - (size - 1))


def align(reference: np.ndarray, candidate: np.ndarray, offset_frames: int) -> np.ndarray:
    shift = offset_frames * FRAME
    if shift > 0:
        candidate = candidate[shift:]
    elif shift < 0:
        candidate = np.pad(candidate, (-shift, 0))
    length = min(len(reference), len(candidate))
    return candidate[:length]


def isolate(tracks: dict[str, np.ndarray]) -> dict[str, np.ndarray]:
    """Keep each 100 ms frame only on the loudest close microphone."""
    names = list(tracks)
    length = min(len(samples) for samples in tracks.values())
    frame_count = length // FRAME
    matrix = np.stack([tracks[name][: frame_count * FRAME] for name in names])
    levels = np.sqrt(np.mean(matrix.reshape(len(names), frame_count, FRAME) ** 2, axis=2) + 1.0)
    winners = np.argmax(levels, axis=0)
    output = {name: np.zeros(frame_count * FRAME, dtype=np.float32) for name in names}
    for index, name in enumerate(names):
        output[name] = matrix[index] * np.repeat(winners == index, FRAME)
    return output


def transcribe(command: str, model: str, wav_path: Path) -> str:
    rendered = command.format(model=shlex.quote(model), wav=shlex.quote(str(wav_path)))
    result = subprocess.run(rendered, shell=True, check=True, text=True, capture_output=True)
    return result.stdout.strip()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--model", action="append", required=True, metavar="NAME=PATH")
    parser.add_argument("--asr-command", required=True)
    args = parser.parse_args()

    models = dict(item.split("=", 1) for item in args.model)
    sources = sorted(args.input.glob("*.wav"))
    if "center.wav" not in {p.name for p in sources} or len(sources) < 4:
        raise SystemExit("input must contain center.wav and at least three close-mic WAV files")

    normalized = args.output / "normalized"
    tracks = {}
    for source in sources:
        target = normalized / source.name
        ffmpeg_normalize(source, target)
        tracks[source.stem] = read_wav(target)

    center = tracks.pop("center")
    aligned = {}
    offsets = {}
    for name, track in tracks.items():
        offsets[name] = best_offset(center, track)
        aligned[name] = align(center, track, offsets[name])
    isolated = isolate(aligned)
    isolated_paths = {}
    for name, track in isolated.items():
        path = args.output / "isolated" / f"{name}.wav"
        write_wav(path, track)
        isolated_paths[name] = path
    center_path = args.output / "normalized" / "center.wav"

    results = {"offset_frames": offsets, "models": {}}
    for model_name, model_path in models.items():
        results["models"][model_name] = {
            "center": transcribe(args.asr_command, model_path, center_path),
            "isolated": {name: transcribe(args.asr_command, model_path, path)
                         for name, path in isolated_paths.items()},
        }
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    lines = ["# Phase 0 report", "", "## Alignment", "", f"Offsets in 100 ms frames: `{offsets}`", "",
             "## Transcripts", "", "The center transcript is the single-phone baseline.", ""]
    for model, values in results["models"].items():
        lines += [f"### {model}", "", "**Center:** " + values["center"], ""]
        for name, text in values["isolated"].items():
            lines += [f"**{name}:** {text}", ""]
    lines += ["## Human comparison", "", "- Wrong words: ", "- Wrong speaker labels: ",
              "- Is multi-phone clearly better? ", "- Chosen model: "]
    (args.output / "report.md").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
