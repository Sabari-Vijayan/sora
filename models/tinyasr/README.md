# Bundled TinyASR models

The app bundles only these gzip-compressed assets:

- `en-es-it-pt.tzf.gz` — TinyASR's English-capable multilingual INT4 model.
- `silero_vad.onnx.gz` — Silero VAD model required by TinyASR.

Source: [`TelegramMessenger/TinyASR`](https://huggingface.co/TelegramMessenger/TinyASR),
released in commit `444b8ff30da9237f4b0e9532bf483d158dde40cb`. The model
repository identifies the assets as Apache-2.0. The ASR training data includes
YODAS v3 (CC BY 3.0); VAD provenance is documented as Silero VAD (MIT). See the
vendored [`native/vendor/tinyasr/README.md`](../../native/vendor/tinyasr/README.md)
and [`LICENSE`](../../native/vendor/tinyasr/LICENSE) for the upstream notices.

SHA-256:

- `en-es-it-pt.tzf.gz`: `7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20`
- `silero_vad.onnx.gz`: `4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13`
