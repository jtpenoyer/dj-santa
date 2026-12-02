#!/usr/bin/env python3
"""Zero-shot voice-clone worker for generate_clip.py (runs inside a clone venv).

  xtts : Coqui XTTS-v2 via the idiap `coqui-tts` fork. Fast on CPU (~20 s per clip).
         Model license: Coqui Public Model License (non-commercial only).
         venv: .venv-clone-xtts  (torch cpu, torchcodec, coqui-tts, six, transformers<5)
  f5   : F5-TTS v1 Base. Steadier pronunciation but slow on CPU (~5 min per clip).
         Model weights: CC-BY-NC 4.0 (non-commercial).
         venv: .venv-clone  (torch cpu, f5-tts)

Writes a raw 24 kHz WAV; generate_clip.py does the loudness/reverb post-processing.
"""
from __future__ import annotations

import argparse
import os
import sys


def run_xtts(text: str, refs: list[str], out: str, seed: int, temperature: float) -> None:
    os.environ.setdefault("COQUI_TOS_AGREED", "1")  # non-commercial CPML acknowledged
    import torch
    from TTS.api import TTS

    tts = TTS("tts_models/multilingual/multi-dataset/xtts_v2").to("cpu")
    torch.manual_seed(seed)
    tts.tts_to_file(
        text=text,
        speaker_wav=refs,
        language="en",
        file_path=out,
        temperature=temperature,
        repetition_penalty=5.0,
        split_sentences=True,
    )


def run_f5(text: str, ref: str, ref_text: str, out: str, seed: int, speed: float) -> None:
    from f5_tts.api import F5TTS

    tts = F5TTS(device="cpu")
    tts.infer(ref, ref_text, text, file_wave=out, nfe_step=32, speed=speed, seed=seed, remove_silence=False)


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--model", choices=["xtts", "f5"], required=True)
    p.add_argument("--text", required=True)
    p.add_argument("--ref-wav", action="append", required=True, help="Reference WAV (repeatable for xtts)")
    p.add_argument("--ref-text", default="", help="Exact transcript of the reference (required for f5)")
    p.add_argument("--out", required=True)
    p.add_argument("--seed", type=int, default=12)
    p.add_argument("--temperature", type=float, default=0.5)
    p.add_argument("--speed", type=float, default=0.95)
    a = p.parse_args()
    if a.model == "xtts":
        run_xtts(a.text, a.ref_wav, a.out, a.seed, a.temperature)
    else:
        if not a.ref_text:
            sys.exit("--ref-text is required for f5")
        run_f5(a.text, a.ref_wav[0], a.ref_text, a.out, a.seed, a.speed)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
