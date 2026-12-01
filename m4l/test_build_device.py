"""python3 -m unittest m4l/test_build_device.py  (builds the device into a temp folder)"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent


class BuildDeviceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp())
        shutil.copy(HERE / "build_device.py", cls.tmp)
        subprocess.run([sys.executable, str(cls.tmp / "build_device.py")], check=True,
                       capture_output=True)
        patcher = json.loads((cls.tmp / "JampleLive.maxpat").read_text())["patcher"]
        cls.boxes = {b["box"]["id"]: b["box"] for b in patcher["boxes"]}
        cls.lines = [(l["patchline"]["source"], l["patchline"]["destination"])
                     for l in patcher["lines"]]
        cls.patcher = patcher

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp)

    def find(self, text):
        [bid] = [i for i, b in self.boxes.items() if b.get("text") == text]
        return bid

    def wired(self, src, outlet, dst, inlet):
        return [[src, outlet], [dst, inlet]] in [[list(s), list(d)] for s, d in self.lines]

    def test_the_voice_id_reaches_the_request_only_through_the_claim_gate(self):
        pattr, to_int = self.find("pattr voice_id"), self.find("t i")
        request = self.find("sprintf get http://localhost:3000/m4l/%s/%ld")
        set_id, gate = self.find("t b i"), self.find("gate 1 1")
        self.assertTrue(self.wired(pattr, 0, to_int, 0), "the float from pattr becomes an int")
        self.assertTrue(self.wired(set_id, 1, request, 1))
        accepted = [d for (s, o), (d, i) in self.lines if s == gate]
        self.assertEqual(1, len(accepted))
        self.assertTrue(self.wired(accepted[0], 0, set_id, 0))
        # nothing else sets the id half of the request
        into_id = [s for s, d in self.lines if list(d) == [request, 1]]
        self.assertEqual([[set_id, 1]], [list(s) for s in into_id])

    def test_a_new_or_taken_id_is_rerolled_and_stored(self):
        roll, pattr = self.find("random 16000000"), self.find("pattr voice_id")
        zeros = [i for i, b in self.boxes.items() if b.get("text") == "sel 0"]
        self.assertTrue(any(self.wired(z, 0, roll, 0) for z in zeros), "0 = new: roll one")
        self.assertTrue(self.wired(roll, 0, self.find("+ 1"), 0))
        later = self.find("deferlow")
        self.assertTrue(self.wired(self.find("+ 1"), 0, later, 0))
        self.assertTrue(self.wired(later, 0, pattr, 0), "stored a tick later, not re-entrantly")
        taken = self.find("r jample_voice_taken")
        [is_me] = [d for (s, o), (d, i) in self.lines if s == taken]
        [mine] = [d for (s, o), (d, i) in self.lines if s == is_me]
        [retract] = [d for (s, o), (d, i) in self.lines if s == mine]
        self.assertTrue(self.wired(retract, 0, roll, 0))

    def test_claim_and_taken_buses_match(self):
        texts = {b.get("text") for b in self.boxes.values()}
        for name in ("jample_voice_claim", "jample_voice_taken"):
            self.assertIn(f"s {name}", texts)
            self.assertIn(f"r {name}", texts)

    def test_no_script_box_for_the_voice_id(self):
        self.assertFalse([b for b in self.boxes.values()
                          if str(b.get("text", "")).startswith(("js ", "v8", "route 0"))])

    def test_two_devices_with_one_stored_id_end_up_with_different_voices(self):
        bus, rolls = {}, iter([500, 777, 900])
        one = Device(self.patcher, bus, token=11, rolls=rolls)
        one.load(0.0)
        self.assertEqual([("current", 501)], one.requests)
        two = Device(self.patcher, bus, token=22, rolls=rolls)
        two.load(one.stored)               # a duplicate of device one
        self.assertEqual([("current", 501)], one.requests, "device one keeps its id")
        self.assertEqual([("current", 778)], two.requests)
        self.assertEqual(778.0, two.stored)
        three = Device(self.patcher, bus, token=33, rolls=rolls)
        three.load(two.stored)
        self.assertEqual([("current", 901)], three.requests)
        reopened = Device(self.patcher, {}, token=44, rolls=rolls)
        reopened.load(501.0)               # alone in the set: keeps its stored id
        self.assertEqual([("current", 501)], reopened.requests)

    def test_the_device_shows_its_stored_and_used_voice_ids(self):
        for source, outlet, prepend, initial in [
                (self.find("pattr voice_id"), 0, "prepend set stored:", "stored: none"),
                (self.find("t b i"), 1, "prepend set voice:", "voice: none")]:
            show, text = self.find(prepend), self.find(initial)
            self.assertTrue(self.wired(source, outlet, show, 0))
            self.assertTrue(self.wired(show, 0, text, 0))
            self.assertEqual("comment", self.boxes[text]["maxclass"])
            self.assertEqual(1, self.boxes[text]["presentation"])

    def test_the_device_shows_a_4_character_build_stamp(self):
        [stamp] = [b for b in self.boxes.values()
                   if str(b.get("text", "")).startswith("build ")]
        self.assertRegex(stamp["text"], r"\Abuild [0-9a-f]{4}\Z")
        self.assertEqual(1, stamp["presentation"])

    def test_the_build_stamp_is_stable_and_changes_with_the_device(self):
        stamp = lambda text: re.search(r"build ([0-9a-f]{4})", text).group(1)
        first = stamp((self.tmp / "JampleLive.maxpat").read_text())
        self.assertEqual(first, stamp(self.build(self.tmp)))
        elsewhere, changed = Path(tempfile.mkdtemp()), Path(tempfile.mkdtemp())
        try:
            source = (self.tmp / "build_device.py").read_text()
            (elsewhere / "build_device.py").write_text(source)
            self.assertEqual(first, stamp(self.build(elsewhere)), "same device, other folder")
            (changed / "build_device.py").write_text(
                source.replace('"Rnd", "Load a random', '"Rand", "Load a random'))
            self.assertNotEqual(first, stamp(self.build(changed)))
        finally:
            shutil.rmtree(elsewhere)
            shutil.rmtree(changed)

    @staticmethod
    def build(folder):
        subprocess.run([sys.executable, str(folder / "build_device.py")], check=True,
                       capture_output=True)
        return (folder / "JampleLive.maxpat").read_text()

    def test_only_the_reveal_script_is_a_dependency(self):
        names = {d["name"] for d in self.patcher["dependency_cache"]}
        self.assertEqual({"jample_reveal.js"}, names)

    def test_amxd_wraps_the_same_patcher(self):
        amxd = (self.tmp / "JampleLive.amxd").read_bytes()
        self.assertTrue(amxd.startswith(b"ampf"))
        self.assertIn((self.tmp / "JampleLive.maxpat").read_bytes().rstrip(b"\n"), amxd)


class Device:
    """A minimal model of the voice-id objects in one device. Outlets fire right to left, as in
    Max; `bus` (shared between devices) stands in for global s/r. Other objects are ignored."""

    def __init__(self, patcher, bus, token, rolls):
        self.boxes = {b["box"]["id"]: b["box"] for b in patcher["boxes"]}
        self.cords = {}
        for line in patcher["lines"]:
            (src, outlet), dst = line["patchline"]["source"], line["patchline"]["destination"]
            self.cords.setdefault((src, outlet), []).append(tuple(dst))
        self.state = {bid: {} for bid in self.boxes}
        self.bus, self.token, self.rolls = bus, token, rolls
        self.requests, self.stored = [], 0.0
        for bid, b in self.boxes.items():
            text = b.get("text", "")
            if text.startswith("r "):
                bus.setdefault(text[2:], []).append((self, bid))

    def load(self, stored):
        self.stored = float(stored)
        [this] = [i for i, b in self.boxes.items() if b.get("text") == "live.thisdevice"]
        self.emit(this, [(0, "bang")])
        queue = self.bus.setdefault("_queue", [])
        while queue:  # the scheduler runs deferred messages after the current one
            device, bid, v = queue.pop(0)
            device.emit(bid, [(0, v)])

    def emit(self, bid, outputs):
        for outlet, value in outputs:
            for dst, inlet in self.cords.get((bid, outlet), []):
                self.receive(dst, inlet, value)

    def receive(self, bid, inlet, v):
        b, st = self.boxes[bid], self.state[bid]
        words = b.get("text", "").split()
        kind = words[0] if words else b["maxclass"]
        out = []
        if kind == "t":
            out = [(i, "bang" if t == "b" else int(v)) for i, t in reversed(list(enumerate(words[1:])))]
        elif kind == "sel":
            out = [(0, "bang")] if int(v) == int(words[1]) else [(1, v)]
        elif kind == "==":
            if inlet: st["r"] = v
            else: out = [(0, int(v == st.get("r", 0)))]
        elif kind == "gate":
            if inlet == 0: st["open"] = v
            elif st.get("open", 1): out = [(0, v)]
        elif kind == "pack":
            if inlet: st["r"] = v
            else: out = [(0, [v, st.get("r", 0)])]
        elif kind == "unpack":
            out = [(1, v[1]), (0, v[0])]
        elif kind == "expr":
            st[inlet] = v
            if inlet == 0:
                out = [(0, int(st[0] == st.get(1, 0) and st.get(2, 0) != st.get(3, 0)))]
        elif kind == "int":
            if inlet: st["v"] = v
            else: out = [(0, st.get("v", 0) if v == "bang" else v)]
        elif kind == "random":
            out = [(0, next(self.rolls))]
        elif kind == "+":
            out = [(0, v + int(words[1]))]
        elif kind == "pattr":
            # Like Max's pattr: a value sent while it is still outputting is ignored.
            if st.get("busy"): return
            if v != "bang": self.stored = float(v)
            st["busy"] = True
            try:
                self.emit(bid, [(0, self.stored)])
            finally:
                st["busy"] = False
            return
        elif kind == "deferlow":
            self.bus.setdefault("_queue", []).append((self, bid, v))
            return
        elif kind == "live.path":
            out = [(0, ["id", self.token])]
        elif kind == "route":
            if v[0] == words[1]: out = [(0, v[1])]
        elif kind == "s":
            for device, r in list(self.bus.get(words[1], [])):
                device.emit(r, [(0, v)])
        elif kind == "sprintf":
            if inlet: st["voice"] = v
            else: self.requests.append((v, st["voice"]))
        elif b["maxclass"] == "message" and words[0] == "symbol":
            out = [(0, words[1])]
        elif b["maxclass"] == "message":
            out = [(0, int(words[0]))]
        self.emit(bid, out)


if __name__ == "__main__":
    unittest.main()
