#!/usr/bin/env python3
"""Generates the thin Jample Max for Live instrument.

    python3 maxJample/build_device.py

writes maxJample/JampleThin.maxpat (readable patcher JSON) and
maxJample/JampleThin.amxd (the same patcher wrapped as a Live instrument).

The device holds no logic. Each button sends one GET to the Rails API:

    GET http://localhost:3000/m4l/<command>/<voice id>

and the reply is {"load": ["replace", "<path>.wav"], "label": "..."}. `load` goes straight
into buffer~, `label` into a comment. Keep's reply adds "reveal": "<Mac path>", which
jample_reveal.js (node.script, keep it next to the .amxd) shows in Finder. Playback is play~ on MIDI notes. See
api/app/controllers/m4l_controller.rb for the commands.

Edit this script and re-run it rather than editing the generated files.
"""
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

# --- voice id: stored with the Live set; a new device picks a random one -------------------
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
is_new = obj("route 0", 760, 280, 2, 2)
new_id = obj("random 100000000", 760, 320, 2, 1)
set_id = obj("t b i", 860, 320, 1, 2, ["bang", "int"])
current = msg("symbol current", 860, 360)
wire(thisdevice, voice_id)          # bang: output the stored id once the device is loaded
wire(voice_id, is_new)
wire(is_new, new_id, 0)             # 0 = never set: make one up and store it
wire(new_id, voice_id)
wire(is_new, set_id, 1, 0)          # an id: set it in sprintf (cold), then fetch the current slice
wire(set_id, request, 1, 1)
wire(set_id, current, 0, 0)
wire(current, request)

# --- reply: pass `load` to buffer~ and `label` to the display ------------------------------
body = obj("dict.unpack body:", 40, 280, 1, 2)
deserialize = obj("dict.deserialize", 40, 320, 1, 1, ["dictionary"])
reply = obj("dict.unpack load: label: reveal:", 40, 360, 1, 4)
buffer = obj("buffer~ ---slice 2", 40, 420, 1, 2, ["float", "bang"])
show_label = obj("prepend set", 260, 400, 1, 1)
label = box("comment", [260, 440, 340, 18], "press Rnd", 1, 0, present=[4, 120, 340, 18])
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
(HERE / "JampleThin.maxpat").write_text(text + "\n")

# .amxd = "ampf" header (instrument: "iiii"), a "meta" chunk, then "ptch" + length + patcher JSON.
payload = text.encode("utf-8") + b"\n\x00"
header = b"ampf" + struct.pack("<I", 4) + b"iiii" + b"meta" + struct.pack("<II", 4, 1)
(HERE / "JampleThin.amxd").write_bytes(header + b"ptch" + struct.pack("<I", len(payload)) + payload)

print(f"{len(boxes)} boxes, {len(lines)} patch cords -> JampleThin.maxpat, JampleThin.amxd")
