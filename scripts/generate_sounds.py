#!/usr/bin/env python3
"""Synthesize studio-clean tactile dome-switch calculator click WAV files."""
import math
import os
import random
import struct
import wave

SAMPLE_RATE = 44100


def write_wav(path: str, samples: list[float]) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    peak = max((abs(s) for s in samples), default=1.0)
    scale = 0.88 / max(peak, 1e-9)
    pcm = bytearray()
    for s in samples:
        v = max(-1.0, min(1.0, s * scale))
        pcm += struct.pack("<h", int(round(v * 32767.0)))
    with wave.open(path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes(bytes(pcm))


def make_key_down() -> list[float]:
    dur = 0.020  # 20 ms crisp snap
    n = int(SAMPLE_RATE * dur)
    rng = random.Random(42)
    out = []
    # Smooth two-pole low-passed noise state for crisp plastic click
    lp = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        # Fast attack (< 0.4ms)
        attack = min(1.0, t / 0.00035)
        # Dome switch snap transient (2.9 kHz + 4.4 kHz, ultra-fast decay)
        snap = (
            0.55 * math.sin(2 * math.pi * 2850 * t) * math.exp(-t * 420.0)
            + 0.30 * math.sin(2 * math.pi * 4350 * t) * math.exp(-t * 580.0)
        )
        # Plastic housing thock body (520 Hz -> 340 Hz pitch drop)
        freq_body = 340.0 + 220.0 * math.exp(-t * 250.0)
        body = 0.48 * math.sin(2 * math.pi * freq_body * t) * math.exp(-t * 210.0)
        # Micro-textured transient burst in first 3ms
        noise = (rng.random() * 2.0 - 1.0)
        lp = lp * 0.45 + noise * 0.55
        burst = 0.25 * lp * math.exp(-t * 750.0)
        # Smooth tail fade-out on final 3ms to guarantee zero click at buffer end
        tail = 1.0 if t < dur - 0.003 else max(0.0, (dur - t) / 0.003)
        out.append(attack * tail * (snap + body + burst))
    return out


def make_key_up() -> list[float]:
    dur = 0.014  # 14 ms softer release
    n = int(SAMPLE_RATE * dur)
    rng = random.Random(99)
    out = []
    lp = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        attack = min(1.0, t / 0.0004)
        snap = 0.28 * math.sin(2 * math.pi * 2100 * t) * math.exp(-t * 520.0)
        body = 0.34 * math.sin(2 * math.pi * 290 * t) * math.exp(-t * 280.0)
        noise = (rng.random() * 2.0 - 1.0)
        lp = lp * 0.6 + noise * 0.4
        burst = 0.14 * lp * math.exp(-t * 850.0)
        tail = 1.0 if t < dur - 0.003 else max(0.0, (dur - t) / 0.003)
        out.append(0.55 * attack * tail * (snap + body + burst))
    return out


def main() -> None:
    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    sounds_dir = os.path.join(base, "resources", "sounds")
    down = make_key_down()
    up = make_key_up()
    write_wav(os.path.join(sounds_dir, "key_down.wav"), down)
    write_wav(os.path.join(sounds_dir, "key_up.wav"), up)
    print(f"Generated key_down.wav ({len(down)} samples) and key_up.wav ({len(up)} samples)")


if __name__ == "__main__":
    main()
