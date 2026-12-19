#!/usr/bin/env python3
"""Synthesizes the game's sound effects and ambience into assets/audio/*.wav.

Pure standard library (math + wave), so it runs anywhere. Edit and re-run this
script rather than hand-editing the WAVs. Mono, 16-bit, 22050 Hz.

    python3 tools/gen_sfx.py
"""
import math
import os
import random
import struct
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(__file__), "..", "assets", "audio")


def env(t, attack, decay):
    """Linear attack, exponential decay."""
    if t < attack:
        return t / attack
    return math.exp(-(t - attack) / decay)


def tone(freq, t, kind="sine"):
    phase = (freq * t) % 1.0
    if kind == "sine":
        return math.sin(2 * math.pi * phase)
    if kind == "square":
        return 1.0 if phase < 0.5 else -1.0
    if kind == "tri":
        return 4 * abs(phase - 0.5) - 1
    raise ValueError(kind)


def bell(freq, t):
    # A few inharmonic partials read as metal rather than a pure beep.
    return (math.sin(2 * math.pi * freq * t)
            + 0.5 * math.sin(2 * math.pi * freq * 2.01 * t)
            + 0.25 * math.sin(2 * math.pi * freq * 3.03 * t)) / 1.75


def render(seconds, fn):
    return [fn(i / RATE) for i in range(int(seconds * RATE))]


def notes(seq, voice):
    """seq: [(start, freq, length)], voice(freq, local_t, length) -> sample."""
    total = max(s + l for s, _, l in seq) + 0.05
    out = [0.0] * int(total * RATE)
    for start, freq, length in seq:
        s0 = int(start * RATE)
        for i in range(int(length * RATE)):
            if s0 + i < len(out):
                out[s0 + i] += voice(freq, i / RATE, length)
    return out


def save(name, samples, gain=0.8):
    peak = max(1e-9, max(abs(s) for s in samples))
    scale = gain / peak
    os.makedirs(OUT, exist_ok=True)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s * scale)) * 32767)) for s in samples))


def chime(freq, t, length):
    return bell(freq, t) * env(t, 0.004, length * 0.35)


def main():
    random.seed(7)
    # UI tap: a short soft tick.
    save("click", render(0.05, lambda t: tone(1400, t, "tri") * env(t, 0.001, 0.008)), 0.35)
    # Money in: two quick bright notes.
    save("coin", notes([(0.0, 1318.5, 0.12), (0.06, 1975.5, 0.22)], chime), 0.5)
    # Goal reward: rising arpeggio.
    save("reward", notes([(0.0, 523.3, 0.3), (0.08, 659.3, 0.3), (0.16, 784.0, 0.3), (0.24, 1046.5, 0.45)], chime), 0.6)
    # Feature unlocked: a soft upward sweep into a chime.
    sweep = render(0.25, lambda t: math.sin(2 * math.pi * (300 * t + 1400 * t * t)) * env(t, 0.02, 0.12) * 0.5)
    ring = notes([(0.0, 1568.0, 0.5), (0.05, 2093.0, 0.5)], chime)
    save("unlock", [a + b for a, b in zip(sweep + [0.0] * len(ring), [0.0] * int(0.18 * RATE) + ring)], 0.6)
    # Factory level up: four-note fanfare, square-ish brass.
    def brass(freq, t, length):
        return (0.6 * tone(freq, t, "square") + 0.4 * tone(freq * 2, t, "tri")) * env(t, 0.01, length * 0.6) * 0.5
    save("level_up", notes([(0.0, 392.0, 0.15), (0.14, 523.3, 0.15), (0.28, 659.3, 0.15), (0.42, 784.0, 0.6)], brass), 0.55)
    # Defect flagged: a low two-tone buzz, falling.
    def buzz(freq, t, length):
        return tone(freq, t, "square") * env(t, 0.005, length * 0.5) * 0.4
    save("defect", notes([(0.0, 330.0, 0.14), (0.13, 247.0, 0.22)], buzz), 0.45)
    # Part shipped / collected: a wooden thunk with a small ring.
    def thunk(t):
        return (math.sin(2 * math.pi * (180 - 120 * t) * t) * env(t, 0.002, 0.05)
                + 0.3 * bell(880, t) * env(t, 0.002, 0.08))
    save("ship", render(0.3, thunk), 0.5)
    # Blocked: two dull blips.
    save("error", notes([(0.0, 196.0, 0.07), (0.1, 196.0, 0.07)], lambda f, t, l: tone(f, t, "tri") * env(t, 0.002, 0.03)), 0.4)
    # Ambience: an 8-second seamless shop-floor loop - mains hum, filtered
    # air noise, and a few distant clanks. Every pitch has a whole number of
    # cycles in the loop and the noise is crossfaded, so it loops cleanly.
    length = 8.0
    n = int(length * RATE)
    hum = [0.10 * math.sin(2 * math.pi * 60 * i / RATE) + 0.05 * math.sin(2 * math.pi * 120 * i / RATE)
           + 0.02 * math.sin(2 * math.pi * 180 * i / RATE) * (0.5 + 0.5 * math.sin(2 * math.pi * 0.25 * i / RATE))
           for i in range(n)]
    raw = []
    y = 0.0
    for _ in range(n + RATE):
        y += 0.02 * (random.uniform(-1, 1) - y)
        raw.append(y)
    fade = RATE
    noise = raw[:n]
    for i in range(fade):
        k = i / fade
        noise[i] = raw[n + i] * (1 - k) + raw[i] * k
    clank_times = [0.9, 3.3, 5.1, 6.7]
    clanks = [0.0] * n
    for c in clank_times:
        pitch = random.choice([523.0, 659.0, 740.0])
        s0 = int(c * RATE)
        for i in range(int(0.6 * RATE)):
            t = i / RATE
            clanks[(s0 + i) % n] += 0.05 * bell(pitch, t) * env(t, 0.002, 0.15)
    save("ambience", [hum[i] + 2.5 * noise[i] + clanks[i] for i in range(n)], 0.35)


if __name__ == "__main__":
    main()
