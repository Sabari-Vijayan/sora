# Phase 0 — laptop experiment

This is deliberately not an Android app. It answers one question before app
development starts: do three close microphones plus a table microphone produce
a better speaker-labelled transcript than the table microphone alone?

## Capture

Use three phones, one per speaker, and a fourth phone in the middle of the
table. Use the same recorder settings on every phone where possible:

- WAV, mono, 16-bit PCM, 16 kHz (or the highest common sample rate)
- airplane mode, with mobile data and Wi-Fi disabled if the recorder permits
- no noise suppression, automatic gain control, or voice enhancement
- at least two minutes of natural English conversation

Before starting, get consent from everyone. Put all phones on the table, start
the four recordings, and make three loud hand claps. Leave a few seconds of
silence before speaking. Keep the original files unchanged and copy them into
`input/` with these names:

```
input/alice.wav
input/bob.wav
input/carla.wav
input/center.wav
```

The names are labels only; `center.wav` is the single-phone baseline. Do not
use a recording made without consent.

## Requirements

- Python 3.10+
- `numpy`
- `ffmpeg` and `ffprobe` on `PATH`
- two or three locally downloaded English sherpa-onnx models

Install the only Python dependency in a virtual environment:

```bash
python3 -m venv .venv
. .venv/bin/activate
python -m pip install numpy
```

The ASR command is intentionally supplied by the caller. sherpa-onnx has
several model families and its command-line arguments differ between releases;
the command must be tested against the installed release and model. It must
accept `{wav}` and `{model}` substitutions and print the transcript to stdout.
For example, point it at a small local wrapper around the exact sherpa-onnx
release installed on the laptop:

```bash
python run_experiment.py \
  --input input \
  --output output \
  --model small=/absolute/path/to/small-model \
  --model medium=/absolute/path/to/medium-model \
  --asr-command 'python /absolute/path/to/my_sherpa_runner.py --model {model} --wav {wav}'
```

`my_sherpa_runner.py` should use the documented `sherpa_onnx.OfflineRecognizer`
API for the installed version, create one stream per WAV, decode it, and print
only the resulting text. Keeping that adapter outside this harness avoids
silently assuming an API for a particular sherpa-onnx release.

## Run

```bash
python phase0/run_experiment.py \
  --input phase0/input \
  --output phase0/output \
  --model model-a=/models/english-a \
  --model model-b=/models/english-b \
  --asr-command 'python /models/run_sherpa.py --model {model} --wav {wav}'
```

The script will:

1. convert all WAV files to mono 16 kHz PCM;
2. align each close microphone to the center track using the clap and a
   correlation refinement;
3. create dominant-speaker tracks by suppressing frames where another close
   microphone is louder;
4. transcribe every isolated track, and the unprocessed center track, with each
   requested model;
5. write `output/results.json` and a human-readable `output/report.md`.

Inspect the report and listen to the generated `output/isolated/*.wav` files.
Record wrong words and wrong speaker labels while comparing with the original
conversation. The checkpoint is passed only if the multi-phone result is
clearly better than the center baseline, and the team chooses one model.

## Limitations

This first experiment uses loudness dominance as a deliberately simple bleed
removal baseline. It is evidence for or against the product idea, not the
production alignment/pipeline from `docs/ARCHITECTURE.md`. It cannot establish
Android foreground-service behaviour, network transfer reliability, or a
30-minute real-phone recording.
