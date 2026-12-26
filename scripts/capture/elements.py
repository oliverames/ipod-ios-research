# elements.py MODEL OUT: cuts interface parts from captured frames. Nothing is redrawn.
# Each entry: section, name, frame (folder|name), search box, how to trim, note.
import sys, json, glob, os, csv
from collections import Counter
from PIL import Image, ImageChops
model, out = sys.argv[1], sys.argv[2]
frames = {}
for j in sorted(glob.glob(f"set/{model}/*/index.json")):
    for e in json.load(open(j)):
        frames.setdefault(e["folder"] + "|" + e["name"], Image.open(os.path.dirname(j) + "/" + e["file"]).convert("RGB"))
N = "03 Now Playing|"
BAR = (0, 0, 320, 24)
E = [
 ("01 Title bar", "Title bar", N + "Playing", BAR, None, "Gradient with a dark line below"),
 ("01 Title bar", "Title bar, empty slice", N + "Playing", (60, 0, 61, 24), None, "One column of the bar, which repeats sideways"),
 ("02 Status icons", "Play", N + "Playing", (0, 0, 32, 23), "bar", "A song is playing"),
 ("02 Status icons", "Pause", N + "Paused", (0, 0, 32, 23), "bar", ""),
 ("02 Status icons", "Fast forward", N + "Fast forward", (0, 0, 32, 23), "bar", "While Next is held"),
 ("02 Status icons", "Rewind", N + "Rewind", (0, 0, 32, 23), "bar", "While Previous is held"),
 ("02 Status icons", "Hold", N + "Hold switch on while playing", (24, 0, 40, 23), "bar", "Hold switch on"),
 ("02 Status icons", "Repeat all", N + "Repeat All", (270, 28, 320, 62), "white", ""),
 ("02 Status icons", "Repeat one", N + "Repeat One", (270, 28, 320, 62), "white", ""),
 ("02 Status icons", "Shuffle", N + "Shuffle Songs from the main menu", (270, 28, 320, 62), "white", ""),
 ("02 Status icons", "Speaker, selected row", N + "Songs list while playing", (285, 26, 309, 47), "row", "Marks the song that is playing"),
 ("03 Battery", "Full", N + "Playing", (284, 0, 320, 23), "bar", ""),
 ("03 Battery", "Charging, frame 1", "09 Power and Start/Battery|Charging, frame 1", (284, 0, 320, 23), "bar", "On power"),
 ("03 Battery", "Charging, frame 5", "09 Power and Start/Battery|Charging, frame 5", (284, 0, 320, 23), "bar", "On power"),
 ("03 Battery", "Charged", "09 Power and Start/Battery|Charged, on power", (284, 0, 320, 23), "bar", "On power"),
 ("04 Lists", "Selection bar", N + "Songs list while playing", (200, 24, 280, 48), None, "Part without text; it spans the row"),
 ("04 Lists", "Scroll bar", N + "Songs list while playing", (308, 24, 320, 240), None, "Track and thumb"),
 ("04 Lists", "Chevron, row", "01 Main Menu|Main menu while playing", (300, 49, 320, 71), "white", ""),
 ("04 Lists", "Chevron, selected row", "01 Main Menu|Main menu while playing", (300, 25, 320, 47), "row", ""),
 ("05 Playback", "Progress bar", N + "Playing", (10, 180, 310, 208), "white", ""),
 ("05 Playback", "Scrubber", N + "Scrubber", (10, 180, 310, 208), "white", ""),
 ("05 Playback", "Volume bar", N + "Volume", (5, 180, 316, 208), "white", "With both speaker icons"),
 ("05 Playback", "Volume bar, lowest", N + "Volume, lowest", (5, 180, 316, 208), "white", ""),
 ("05 Playback", "Volume bar, highest", N + "Volume, highest", (5, 180, 316, 208), "white", ""),
 ("05 Playback", "Speaker, quiet", N + "Volume, lowest", (5, 180, 23, 208), "white", ""),
 ("05 Playback", "Speaker, loud", N + "Volume, lowest", (288, 180, 316, 208), "white", ""),
 ("05 Playback", "Rating dots", N + "Rating, none", (50, 166, 280, 208), "white", ""),
 ("06 Artwork", "Artwork with frame", N + "Playing", (8, 58, 124, 172), "white", "Sample artwork"),
 ("07 Type", "Title", N + "Playing", (90, 0, 230, 22), "bar", "Title bar"),
 ("07 Type", "Song details", N + "Playing", (126, 70, 316, 160), "white", ""),
 ("07 Type", "Times", N + "Playing", (10, 210, 310, 236), "white", ""),
 ("07 Type", "Row text", "01 Main Menu|Main menu while playing", (0, 48, 298, 240), "white", ""),
] + [("05 Playback", f"Rating, {i} star" + "s" * (i > 1), N + f"Rating, {i} star" + "s" * (i > 1), (50, 166, 280, 208), "white", "") for i in range(1, 6)]
E += [("03 Battery", f"Level {i}", f"09 Power and Start/Battery|Level {i}", (284, 0, 320, 23), "bar", "") for i in range(1, 10)]
K, C, S, P = "06 Extras/Clock|", "06 Extras/Calendars|", "02 Music/Search|", "04 Photos|"
W, L, B = "06 Extras/Stopwatch|", "06 Extras/Screen Lock|", "07 Settings/Brightness|"
def cell(c, r): return (3 + 45 * c, 45 + 32 * r, 47 + 45 * c, 77 + 32 * r)
E += [
 ("08 Clock", "Clock face, day", K + "Two clocks, day and night", (4, 25, 58, 77), "white", "6 AM to 6 PM"),
 ("08 Clock", "Clock face, night", K + "Two clocks, New Clock selected", (4, 79, 58, 131), "white", "6 PM to 6 AM"),
 ("08 Clock", "New clock", K + "Two clocks, day and night", (4, 133, 58, 185), "white", "Dashed outline"),
 ("08 Clock", "Number picker", "06 Extras/Alarm Clock|Alarm Time - hour", (110, 98, 215, 168), "white", "The arrows show that the wheel changes the number"),
 ("09 Calendar", "Weekday names", C + "Month", (0, 25, 320, 44), "white", ""),
 ("09 Calendar", "Day", C + "Month", cell(1, 1), "white", ""),
 ("09 Calendar", "Day with event", C + "Month", cell(0, 1), "white", "Red flag"),
 ("09 Calendar", "Selected day", C + "Month - another day selected", cell(3, 2), "white", ""),
 ("09 Calendar", "Selected day with event", C + "Month", cell(2, 2), "white", "White flag"),
 ("09 Calendar", "Day in another month", C + "Month", cell(1, 0), "white", ""),
 ("09 Calendar", "Day in another month with event", C + "Month", cell(0, 5), "white", "Gray flag"),
 ("12 Question", "Question box", P[:-1] + "/Slideshow|TV Out question", (0, 24, 320, 240), None, "Message with two choices"),
 ("11 Photos", "Selected photo", P + "Thumbnails", (5, 25, 57, 69), "white", "Yellow frame; sample picture"),
 ("11 Photos", "Photo", P + "Thumbnails - second photo selected", (5, 25, 57, 69), "white", "Sample picture"),
 ("08 Clock", "Stopwatch display", W + "Ready - Start selected", (6, 24, 314, 192), None, ""),
] + [("08 Clock", f"Button, {n}", W + f, (52, 196, 152, 230) if left else (167, 196, 267, 230), None, "Selected" if sel else "") for n, f, left, sel in (
 ("Start, selected", "Ready - Start selected", 1, 1), ("Start", "Ready - Clear selected", 1, 0), ("Clear", "Ready - Start selected", 0, 0), ("Clear, selected", "Ready - Clear selected", 0, 1),
 ("Pause, selected", "Running - Pause selected", 1, 1), ("Lap, selected", "Running - Lap selected", 0, 1), ("Resume, selected", "Paused - Resume selected", 1, 1), ("Done, selected", "Paused - Done selected", 0, 1))] + [
 ("13 Lock", "Dial", L + "Enter New Code - digit 2", (91, 94, 227, 230), None, "On brushed metal"),
 ("13 Lock", "Digit", L + "Enter New Code - digit 2", (56, 39, 98, 77), None, ""),
 ("13 Lock", "Selected digit", L + "Enter New Code - digit 2", (111, 39, 153, 77), None, ""),
 ("14 Settings bars", "Volume limit", "07 Settings/Volume Limit|Volume Limit", (8, 172, 316, 206), "white", "The triangle marks the limit"),
 ("14 Settings bars", "Brightness", B + "Brightness", (10, 112, 316, 150), "white", ""),
 ("14 Settings bars", "Brightness, lowest", B + "Lowest", (10, 112, 316, 150), "white", ""),
 ("14 Settings bars", "Brightness, highest", B + "Highest", (10, 112, 316, 150), "white", ""),
]
if model == "5.5G": E += [
 ("10 Search", "Search panel", S + "Search - empty", (0, 168, 320, 240), None, ""),
 ("10 Search", "Search panel with a letter", S + "Results while typing", (0, 168, 320, 240), None, "The number is the count of results"),
 ("10 Search", "Selected letter", S + "Search - empty", (7, 194, 27, 218), None, ""),
 ("10 Search", "Selected delete key", S + "Letter picker - delete key selected", (246, 217, 268, 238), None, ""),
 ("10 Search", "Selected DONE", S + "Letter picker - DONE selected", (264, 214, 314, 238), None, ""),
 ("10 Search", "Album mark", S + "Results while typing", (2, 72, 24, 95), "white", "Beside an album in the results"),
]
if model == "5G": E = [x for x in E if x[1:3] != ("Brightness, highest", B + "Highest")]; E = [(a, "Brightness, highest", *r) if n == "Brightness" else (a, n, *r) for a, n, *r in E]
rows, missing = [], []
for section, name, key, (x0, y0, x1, y1), trim, note in E:
    f = frames.get(key)
    if f is None: missing.append((section, name, key)); continue
    if trim:
        w, h = x1 - x0, y1 - y0
        back = Image.new("RGB", (w, h), "white") if trim == "white" else f.crop((60 if trim == "bar" else 270, y0, 61 if trim == "bar" else 271, y1)).resize((w, h), 0)
        d = ImageChops.difference(f.crop((x0, y0, x1, y1)), back).point(lambda v: 255 * (v > {"row": 24, "bar": 12, "white": 0}[trim]))
        box = d.getbbox()
        if not box: missing.append((section, name, key + " (nothing there)")); continue
        x0, y0, x1, y1 = x0 + box[0], y0 + box[1], x0 + box[2], y0 + box[3]
    im = f.crop((x0, y0, x1, y1)); raw = im.tobytes()
    d = f"{out}/Elements/{section}"; os.makedirs(d, exist_ok=True)
    im.save(f"{d}/{name}.png"); im.resize((im.width * 4, im.height * 4), 0).save(f"{d}/{name} @4x.png")
    on = [k.replace("|", " / ") for k, g in frames.items() if g.crop((x0, y0, x1, y1)).tobytes() == raw]
    c = Counter(im.get_flattened_data())
    rows.append([section, name, x1 - x0, y1 - y0, x0, y0, 320 - x1, 240 - y1, len(c), " ".join("#%02X%02X%02X" % k for k, _ in c.most_common(6)), key.replace("|", " / "), len(on), "; ".join(on[:12]), note])
os.makedirs(out, exist_ok=True)
with open(f"{out}/Elements.csv", "w", newline="") as f:
    w = csv.writer(f); w.writerow("Section,Name,Width,Height,Left,Top,Right margin,Bottom margin,Colors,Most common colors,Cut from,Screens,Appears on,Note".split(",")); w.writerows(rows)
print(len(rows), "cut;", len(missing), "missing:", *(f"{a}/{b}" for a, b, _ in missing), sep="\n ")
