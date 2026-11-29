#!/usr/bin/env python3
"""Beat times and beat-tracking confidence for one audio file, for Track#detect_tempo.

Usage: aubio_tempo.py PATH

Prints JSON: {"beats": ["1.234567", ...], "confidence": 1.23}
Uses the same tempo tracker and settings as the aubiotrack CLI (method "default", buffer 1024,
hop 512), so the beats match aubiotrack's. aubiotrack can't report confidence, which is why this
exists: on music with no steady pulse aubio still returns a grid at a default tempo near 120 BPM,
but its confidence stays close to 0. "confidence" is the mean of aubio's per-frame confidence.
Exits non-zero with a message on stderr if the file can't be read.
"""
import json
import sys

import aubio

WIN, HOP = 1024, 512


def main(path):
    try:
        src = aubio.source(path, 0, HOP)
    except RuntimeError as e:
        sys.exit(f"aubio_tempo: cannot open {path}: {e}")
    tracker = aubio.tempo("default", WIN, HOP, src.samplerate)
    beats, total, frames = [], 0.0, 0
    while True:
        try:
            samples, read = src()
        except RuntimeError as e:
            # A decode error partway through (some mp3s have corrupt frames): keep the beats
            # found so far rather than losing the whole file.
            print(f"aubio_tempo: stopped reading {path} early: {e}", file=sys.stderr)
            break
        if tracker(samples)[0]:
            beats.append("%.6f" % tracker.get_last_s())
        total += tracker.get_confidence()
        frames += 1
        if read < HOP:
            break
    print(json.dumps({"beats": beats, "confidence": round(total / frames, 4) if frames else 0.0}))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: aubio_tempo.py PATH")
    main(sys.argv[1])
