#!/usr/bin/env python3
"""Generates the thin Jample Max for Live instrument.

    python3 m4l/build_device.py

writes m4l/JampleThin.maxpat (readable patcher JSON) and
m4l/JampleThin.amxd (the same patcher wrapped as a Live instrument).

The device holds no logic. Each button sends one GET to the Rails API:

    GET http://localhost:3000/m4l/<command>/<voice id>

and the reply is {"load": ["replace", "<path>.wav"], "label": "..."}. `load` goes straight
into buffer~, `label` into a comment. Keep's reply adds "reveal": "<Mac path>", which
jample_reveal.js (node.script, keep it next to the .amxd) shows in Finder.
Each device in the set gets its own voice id from plain Max objects (no script file, which
Max in Live may not be able to read next to the .amxd); see "voice id" below.
Playback is play~ on MIDI notes. See api/app/controllers/m4l_controller.rb for the commands.

Edit this script and re-run it rather than editing the generated files.
"""
import hashlib
import json
import struct
from pathlib import Path

HERE = Path(__file__).resolve().parent
API = "http://localhost:3000/m4l"

# (command, button label, hint)
COMMANDS = [
    ("random", "Rnd", "Load a random slice from the current filter"),
    ("back", "Back", "Previous slice in this device's history"),
    ("forward", "Fwd", "Next slice in this device's history"),
    ("earlier", "<", "Move the slice one onset earlier"),
    ("later", ">", "Move the slice one onset later"),
    ("shrink", "-", "Make the slice one onset shorter"),
    ("grow", "+", "Make the slice one onset longer"),
    ("nudge_earlier", "<3ms", "Start the slice 3 ms earlier"),
    ("nudge_later", "3ms>", "Start the slice 3 ms later"),
    ("keep", "Keep", "Copy the slice to ~/Music/jample_slices"),
]

boxes, lines, parameters = [], [], {}


def box(maxclass, rect, text=None, inlets=1, outlets=0, outlettype=None, present=None, **extra):
    """Adds a box and returns its id."""
    bid = f"obj-{len(boxes) + 1}"
    b = {"id": bid, "maxclass": maxclass, "numinlets": inlets, "numoutlets": outlets,
         "outlettype": outlettype if outlettype is not None else [""] * outlets,
         "patching_rect": [float(v) for v in rect]}
    if text is not None:
        b["text"] = text
    if present is not None:
        b["presentation"] = 1
        b["presentation_rect"] = [float(v) for v in present]
    b.update(extra)
    boxes.append({"box": b})
    return bid


def obj(text, x, y, inlets, outlets, outlettype=None, width=None):
    return box("newobj", [x, y, width or 7 * len(text) + 14, 22], text, inlets, outlets, outlettype)


def msg(text, x, y):
    return box("message", [x, y, 7 * len(text) + 16, 22], text, 2, 1)


def wire(src, dst, outlet=0, inlet=0):
    lines.append({"patchline": {"source": [src, outlet], "destination": [dst, inlet]}})


def live_button(name, hint, x, present):
    bid = box("live.button", [x, 10, 30, 30], None, 1, 1, present=present,
              parameter_enable=1, hint=hint, annotation=hint, annotation_name=name,
              varname=name,
              saved_attribute_attributes={"valueof": {
                  "parameter_longname": name, "parameter_shortname": name,
                  "parameter_annotation_name": name, "parameter_enum": ["off", "on"],
                  "parameter_mmax": 1, "parameter_modmode": 0, "parameter_type": 2}})
    parameters[bid] = [name, name, 0]
    return bid


# --- request: one sprintf for every command -------------------------------------------------
request = obj(f"sprintf get {API}/%s/%ld", 40, 200, 2, 1)
maxurl = obj("maxurl", 40, 240, 1, 2, ["dictionary", ""])
wire(request, maxurl)

# --- buttons: each bangs a message box that names its command --------------------------------
for i, (command, label, hint) in enumerate(COMMANDS):
    x = 40 + i * 70
    px = 4 + i * 34
    button = live_button(command, hint, x, [px, 4, 30, 30])
    box("comment", [x, 44, 60, 18], label, 1, 0, present=[px - 2, 34, 36, 16],
        textjustification=1, fontsize=9.0)
    # "symbol <command>" so sprintf's %s gets a plain symbol
    command_msg = msg(f"symbol {command}", x, 130)
    wire(button, command_msg)
    wire(command_msg, request)

# --- voice id: stored with the Live set; unique among the JampleThins in it --------------
thisdevice = obj("live.thisdevice", 760, 200, 1, 3, ["bang", "int", "int"])
voice_id = box("newobj", [760, 240, 90, 22], "pattr voice_id", 1, 3, varname="voice_id",
               saved_object_attributes={"parameter_enable": 1, "parameter_mappable": 0},
               saved_attribute_attributes={"valueof": {
                   "parameter_longname": "voice_id", "parameter_shortname": "voice_id",
                   "parameter_type": 0, "parameter_mmax": 1000000000.0, "parameter_modmode": 3,
                   "parameter_invisible": 1,
                   # Without an initial value a fresh pattr outputs nothing when banged, so the
                   # random-id branch never ran and every device used voice id 0.
                   "parameter_initial": [0.0], "parameter_initial_enable": 1}})
parameters[voice_id] = ["voice_id", "voice_id", 0]
# The API keys everything (current slice, history) by the id, so two devices with one id drive
# one voice. Live copies the pattr value when a device or track is duplicated, copied or saved
# as a preset, so a copy loads holding another device's id. To catch that, every device
# announces the id it is about to use ("claim", with its token: its Live object id) on a global
# send; a device already using that id answers "taken" with the claimer's token, and the
# claimer rolls a new one. The first device holding an id keeps it (on opening a set, the first
# one loaded). A new device holds 0 and always rolls. A new id is stored in the pattr, which
# echoes it back into the same chain, so it is claimed in turn.
# The pattr outputs a float (0.00), so `t i` converts it first: the old `route 0` never matched
# 0.00, the random branch never ran, and every device used voice id 0.
X, Y = 760, 280
startup = obj("t b b", X, Y, 1, 2, ["bang", "bang"])
this_path = obj("live.path this_device", X + 120, Y + 30, 1, 3, ["", "", ""])
route_id = obj("route id", X + 120, Y + 60, 2, 2)
token = obj("t i i", X + 120, Y + 90, 1, 2, ["int", "int"])   # this device's token
to_int = obj("t i", X, Y + 120, 1, 1, ["int"])
incoming = obj("t i i", X, Y + 150, 1, 2, ["int", "int"])
still = obj("==", X + 200, Y + 270, 2, 1, ["int"])             # is this id still the latest?
is_new = obj("sel 0", X, Y + 180, 2, 2, ["bang", ""])
roll = obj("random 16000000", X - 150, Y + 210, 2, 1, ["int"])
plus_one = obj("+ 1", X - 150, Y + 240, 2, 1, ["int"])
# pattr ignores a value sent to it while it is still outputting (the new id is made inside the
# pattr's own output), so the store waits for the next scheduler tick. Without this, Live
# showed "stored: 0.00, voice: none": the id was rolled but never stored.
later = obj("deferlow", X - 150, Y + 270, 1, 1)
announce = obj("t i i", X + 60, Y + 210, 1, 2, ["int", "int"])
claim = obj("pack 0 0", X + 140, Y + 240, 2, 1)
send_claim = obj("s jample_voice_claim", X + 140, Y + 270, 1, 0)
check = obj("t i i", X + 60, Y + 240, 1, 2, ["int", "int"])
gate = obj("gate 1 1", X + 60, Y + 300, 2, 1)
accepted = obj("t i i", X + 60, Y + 330, 1, 2, ["int", "int"])
set_id = obj("t b i", X + 60, Y + 360, 1, 2, ["bang", "int"])
current = msg("symbol current", X + 60, Y + 390)

wire(thisdevice, startup)           # the device is loaded
wire(startup, this_path, 1, 0)      # right first: learn this device's token
wire(this_path, route_id)
wire(route_id, token)
wire(startup, voice_id, 0, 0)       # then output the stored id
wire(voice_id, to_int)
wire(to_int, incoming)
wire(incoming, still, 1, 1)         # remember the latest id to arrive
wire(incoming, is_new, 0, 0)
wire(is_new, roll, 0, 0)            # 0 = never set: make one up
wire(roll, plus_one)
wire(plus_one, later)
wire(later, voice_id)               # store it; the pattr echoes it back through this chain
wire(is_new, announce, 1, 0)        # an id: claim it first...
wire(announce, claim, 1, 0)
wire(token, claim, 1, 1)
wire(claim, send_claim)
wire(announce, check, 0, 0)         # ...then use it, unless the claim made us roll a new one
wire(check, still, 1, 0)
wire(still, gate, 0, 0)
wire(check, gate, 0, 1)
wire(gate, accepted)
wire(set_id, request, 1, 1)         # set it in sprintf (cold), then fetch the current slice
wire(set_id, current, 0, 0)
wire(current, request)
wire(accepted, set_id, 0, 0)

# Answer other devices' claims: X is taken if it is my current id and the claimer isn't me.
listen = obj("r jample_voice_claim", X + 300, Y, 1, 1)
unpack = obj("unpack 0 0", X + 300, Y + 30, 1, 2, ["int", "int"])
conflict = obj("expr ($i1 == $i2) && ($i3 != $i4)", X + 300, Y + 90, 4, 1)
is_conflict = obj("sel 1", X + 300, Y + 120, 2, 2, ["bang", ""])
claimer = obj("int", X + 400, Y + 120, 2, 1, ["int"])
send_taken = obj("s jample_voice_taken", X + 300, Y + 150, 1, 0)
wire(listen, unpack)
wire(unpack, conflict, 1, 2)
wire(unpack, claimer, 1, 1)
wire(unpack, conflict, 0, 0)
wire(accepted, conflict, 1, 1)      # my current id
wire(token, conflict, 0, 3)         # my token
wire(conflict, is_conflict)
wire(is_conflict, claimer, 0, 0)
wire(claimer, send_taken)

# Told my claim is taken: roll a new id.
taken = obj("r jample_voice_taken", X + 300, Y + 210, 1, 1)
is_me = obj("==", X + 300, Y + 240, 2, 1, ["int"])
mine = obj("sel 1", X + 300, Y + 270, 2, 2, ["bang", ""])
wire(taken, is_me)
wire(token, is_me, 0, 1)
wire(is_me, mine)
# The new id arrives only after the deferlow, so first mark the claimed id as no longer the
# latest (ids are never 0): the claim's `still` check then drops it instead of using it.
retract = obj("t b b", X + 300, Y + 300, 1, 2, ["bang", "bang"])
zero = msg("0", X + 380, Y + 330)
wire(mine, retract)
wire(retract, zero, 1, 0)
wire(zero, still, 0, 1)
wire(retract, roll, 0, 0)
# Show the ids on the device, to check by eye that each JampleThin gets its own: "stored" is
# what the pattr outputs (the js input), "voice" is the id that goes into the request.
# "voice: none" means the js never handed one out.
show_stored = obj("prepend set stored:", 760, 400, 1, 1)
stored_text = box("comment", [760, 440, 160, 18], "stored: none", 1, 0,
                  present=[4, 140, 168, 16], fontsize=9.0)
show_voice = obj("prepend set voice:", 940, 400, 1, 1)
voice_text = box("comment", [940, 440, 160, 18], "voice: none", 1, 0,
                 present=[176, 140, 168, 16], fontsize=9.0)
wire(voice_id, show_stored)
wire(show_stored, stored_text)
wire(set_id, show_voice, 1, 0)
wire(show_voice, voice_text)

# --- reply: pass `load` to buffer~ and `label` to the display ------------------------------
body = obj("dict.unpack body:", 40, 280, 1, 2)
deserialize = obj("dict.deserialize", 40, 320, 1, 1, ["dictionary"])
reply = obj("dict.unpack load: label: reveal:", 40, 360, 1, 4)
buffer = obj("buffer~ ---slice 2", 40, 420, 1, 2, ["float", "bang"])
show_label = obj("prepend set", 260, 400, 1, 1)
label = box("comment", [260, 440, 340, 18], "press Rnd", 1, 0, present=[4, 120, 290, 18])
# Build stamp: the first 4 hex digits of a hash of the generated patcher, filled in below.
# It changes with every change to the device, so you can see whether Live runs the latest build.
BUILD_PLACEHOLDER = "build ????"
box("comment", [620, 440, 80, 18], BUILD_PLACEHOLDER, 1, 0, present=[298, 120, 48, 18],
    fontsize=9.0, textjustification=2)
wire(maxurl, body)
wire(body, deserialize)
wire(deserialize, reply)
wire(reply, buffer, 0)
wire(reply, show_label, 1)
wire(show_label, label)

# --- keep: the reply's `reveal` is the kept file's Mac path; show it in Finder ---------------
# node.script runs jample_reveal.js (next to this script) in Max's built-in Node.
# Not "reveal": node.script rejected it ("extra arguments for message reveal"), apparently
# treating it as one of its own messages before the script sees it.
reveal = obj("prepend show_in_finder", 260, 360, 1, 1)
finder = box("newobj", [260, 400, 220, 22], "node.script jample_reveal.js @autostart 1", 1, 2,
             saved_object_attributes={"autostart": 1, "defer": 0, "watch": 0})
wire(reply, reveal, 2)
wire(reveal, finder)

waveform = box("waveform~", [260, 470, 340, 64], None, 5, 6,
               ["float", "float", "float", "float", "list", ""],
               present=[4, 54, 340, 64], buffername="---slice")

# --- playback: note-on starts the slice, velocity 0 stops it --------------------------------
notein = obj("notein", 640, 420, 1, 3, ["int", "int", "int"])
note_on = obj("stripnote", 640, 460, 2, 2, ["int", "int"])
note_off = obj("sel 0", 720, 460, 2, 2, ["bang", ""])
start = msg("start", 640, 500)
stop = msg("stop", 720, 500)
play = obj("play~ ---slice 2", 640, 540, 1, 3, ["signal", "signal", "bang"])
out = obj("plugout~", 640, 580, 2, 2, ["signal", "signal"])
wire(notein, note_on, 0, 0)
wire(notein, note_on, 1, 1)
wire(notein, note_off, 1, 0)
wire(note_on, start)
wire(note_off, stop)
wire(start, play)
wire(stop, play)
wire(play, out, 0, 0)
wire(play, out, 1, 1)

patcher = {
    "patcher": {
        "fileversion": 1,
        "appversion": {"major": 9, "minor": 0, "revision": 7, "architecture": "x64", "modernui": 1},
        "classnamespace": "box",
        "rect": [100.0, 100.0, 1000.0, 700.0],
        "openrect": [0.0, 0.0, 0.0, 169.0],
        "openinpresentation": 1,
        "default_fontsize": 10.0,
        "default_fontname": "Arial Bold",
        "gridsize": [8.0, 8.0],
        "boxanimatetime": 500,
        "boxes": boxes,
        "lines": lines,
        "parameters": {**parameters, "inherited_shortname": 1},
        "dependency_cache": [{"name": "jample_reveal.js", "bootpath": str(HERE), "type": "TEXT",
                              "implicit": 1}],
        "latency": 0,
        "is_mpe": 0,
        "minimum_live_version": "",
        "minimum_max_version": "",
        "platform_compatibility": 0,
        "autosave": 0,
        # Live crashes (null pointer in project_deserialize_searchpath) if any of these project
        # keys are missing, so this mirrors what Max itself writes into an .amxd.
        "project": {"version": 1, "creationdate": 3644860596, "modificationdate": 3644860596,
                    "viewrect": [0.0, 0.0, 300.0, 500.0], "autoorganize": 1,
                    "hideprojectwindow": 1, "showdependencies": 1, "autolocalize": 0,
                    "contents": {"patchers": {}, "code": {}, "other": {}},
                    "layout": {}, "searchpath": {}, "detailsvisible": 0,
                    "amxdtype": 1768515945, "readonly": 0, "devpathtype": 0, "devpath": ".",
                    "sortmode": 0, "viewmode": 0, "includepackages": 0},
        "external_mpe_tuning_enabled": 0,
        "saved_attribute_attributes": {"default_plcolor": {"expression": ""}},
        "oscreceiveudpport": 0,
    }
}

text = json.dumps(patcher, indent=1)
# Hashed with the placeholder in place and without this folder's path (dependency_cache), so
# the stamp depends only on the device itself, not on where it was built.
build = hashlib.sha1(text.replace(json.dumps(str(HERE))[1:-1], "").encode("utf-8")).hexdigest()[:4]
text = text.replace(BUILD_PLACEHOLDER, f"build {build}")
(HERE / "JampleThin.maxpat").write_text(text + "\n")

# .amxd = "ampf" header (instrument: "iiii"), a "meta" chunk, then "ptch" + length + patcher JSON.
payload = text.encode("utf-8") + b"\n\x00"
header = b"ampf" + struct.pack("<I", 4) + b"iiii" + b"meta" + struct.pack("<II", 4, 1)
(HERE / "JampleThin.amxd").write_bytes(header + b"ptch" + struct.pack("<I", len(payload)) + payload)

print(f"build {build}: {len(boxes)} boxes, {len(lines)} patch cords -> JampleThin.maxpat, JampleThin.amxd")
