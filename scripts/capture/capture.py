# capture.py MODEL GROUP: takes the named screens of the image set. Frames go to set/MODEL/GROUP with an index.
from drv import *
import sys, json, re, traceback
model, group = sys.argv[1], sys.argv[2]
OUT = f"{T}/set/{model}/{group}"
os.makedirs(OUT, exist_ok=True)
for f in os.listdir(OUT): os.remove(f"{OUT}/{f}")
FW = {"5G": A + "/Firmware/iPod_13.1.3/Firmware-13.6.3", "5.5G": A + "/Firmware/iPod_25.1.3/Firmware-25.6.3"}[model]
index, seen = [], {}
M = {
    "home": ["Music", "Photos", "Videos", "Extras", "Settings", "Shuffle Songs"],
    "Music": ["Playlists", "Artists", "Albums", "Songs", "Podcasts", "Genres", "Composers", "Audiobooks"] + (["Search"] if model == "5.5G" else []),
    "Extras": ["Clock", "Games", "Contacts", "Calendars", "Notes", "Stopwatch", "Screen Lock"],
    "Settings": ["About", "Main Menu", "Shuffle", "Repeat", "Volume Limit", "Backlight Timer"] + ["Brightness"] + ["Audiobooks", "EQ", "Compilations", "Sound Check", "Clicker", "Date & Time", "Contacts", "Language", "Legal", "Reset All Settings"],
    "Photos": ["Slideshow Settings", "Photo Library", "Coast", "Hills", "Cabin"],
    "Videos": ["Video Playlists", "Movies", "Music Videos", "TV Shows", "Video Podcasts", "Video Settings"],
    "Slideshow Settings": ["Time Per Slide", "Music", "Repeat", "Shuffle Photos", "Transitions", "TV Out", "TV Signal"],
    "Clock": ["California", "New Clock"],
    "California": ["Alarm Clock", "Change City", "Daylight Saving Time", "Delete This Clock", "Sleep Timer"],
    "Date & Time": ["Set Time Zone", "Set Date & Time", "Daylight Saving Time", "Time", "Time in Title"],
}
p = None
def open_pod(disk="capture", menu=True, before=()):
    global p
    if p: p.quit()
    p = Pod2(f"{A}/Disks/{disk}-{model}.img", model, FW)
    for c in before: p(c)
    if menu: p.start(); p("save home")
def shot(folder, name, how, sel="", note=""):
    im = p.img(); k = (folder, im.tobytes())
    if k in seen: return
    seen[k] = 1
    f = f"{len(index):03d}.png"; im.save(f"{OUT}/{f}")
    index.append(dict(file=f, folder=folder, name=name, how=how, selected=sel, note=note))
def goto(*names, enter=True):
    """Starts at the main menu and opens each name in turn; the last is only highlighted if enter is false."""
    p("load home"); menu = "home"
    for i, n in enumerate(names):
        r = n if isinstance(n, int) else M[menu].index(n)
        p.row(r)
        if i == len(names) - 1 and not enter: return
        p.act("press select"); menu = n
def how(*names): return " > ".join(["Main menu"] + [str(n) for n in names])
def rows(folder, title, names, path):
    """One picture for each highlighted row."""
    goto(*path)
    for i, n in enumerate(names):
        if i: p.row(1)
        shot(folder, f"{title} - {n} selected", how(*path), n)
def pages(folder, title, path=None, h=None, limit=12):
    if path is not None: goto(*path)
    h = h or how(*(path or ()))
    shot(folder, f"{title} - top", h, "first row")
    last = p.img()
    for i in range(1, limit):
        p.row(8); im = p.img()
        if im.tobytes() == last.tobytes(): break
        last = im; shot(folder, f"{title} - part {i + 1}", h + ", scrolled down")
def cycle(folder, title, values, h, wait=.6):
    """Presses Select through the values of a setting that changes in place."""
    for v in values: p("press select", f"run {wait}"); shot(folder, f"{title} - {v}", h + ", press Select", title)

def home_music():
    F = "01 Main Menu"
    rows(F, "Main menu", M["home"], ())
    F = "02 Music"
    rows(F, "Music menu", M["Music"], ("Music",))
    F = "02 Music/Playlists"
    rows(F, "Playlists", ["Morning Coffee", "Road Trip", "Late Night", "On-The-Go"], ("Music", "Playlists"))
    goto("Music", "Playlists", 0); shot(F, "Playlist songs", how("Music", "Playlists", "Morning Coffee"), "first song")
    goto("Music", "Playlists", 3); shot(F, "On-The-Go when empty", how("Music", "Playlists", "On-The-Go"), "", "Empty state")
    F = "02 Music/Artists"
    pages(F, "Artists", ("Music", "Artists")); goto("Music", "Artists", 0); shot(F, "All Albums", how("Music", "Artists", "All"), "All")
    p.act("press select"); shot(F, "All songs", how("Music", "Artists", "All", "All"), "first song")
    goto("Music", "Artists", 6); shot(F, "Albums by one artist", how("Music", "Artists", "The Paper Lanterns"), "All")
    p.row(1); p.act("press select"); shot(F, "Album songs", how("Music", "Artists", "The Paper Lanterns", "Harbor Lights"), "first song")
    F = "02 Music/Albums"; pages(F, "Albums", ("Music", "Albums"))
    F = "02 Music/Songs"; pages(F, "Songs", ("Music", "Songs"))
    goto("Music", "Songs"); p("scroll 900", "run 0.05"); shot(F, "Fast scrolling letter", how("Music", "Songs") + ", turn the wheel quickly", "", "Letter overlay, if shown")
    for i in range(6): p("scroll 60", "run 0.05"); shot(F, f"Fast scrolling {i + 1}", how("Music", "Songs") + ", turn the wheel quickly")
    F = "02 Music/Podcasts"; rows(F, "Podcasts", ["Field Notes Weekly", "Small Engine Radio"], ("Music", "Podcasts"))
    goto("Music", "Podcasts", 0); shot(F, "Episodes, unplayed", how("Music", "Podcasts", "Field Notes Weekly"), "first episode", "Blue dots mark unplayed episodes")
    F = "02 Music/Genres"; pages(F, "Genres", ("Music", "Genres")); goto("Music", "Genres", 1); shot(F, "Artists in a genre", how("Music", "Genres", "Alternative"), "All")
    F = "02 Music/Composers"; pages(F, "Composers", ("Music", "Composers"))
    F = "02 Music/Audiobooks"; rows(F, "Audiobooks", ["The Lighthouse Keeper's Almanac", "Notes from a Slow Train"], ("Music", "Audiobooks"))
    onthego()

def onthego():
    F = "02 Music/On-The-Go"; h = how("Music", "Songs") + ", hold Select on a song"
    goto("Music", "Songs"); p("down select")
    for i in range(14): p("run 0.1"); shot(F, f"Adding a song, row blinks {i}", h, "After the Rain")
    p("up select", "run 0.5"); p.row(2); p("press select 1.2", "run 0.5")
    p("save otg")
    def lst(): p("load otg"); p.back(2); p("run .4");
    lst(); shot("02 Music", "Music menu after adding", h)
    p.row(-3) if False else None
    p.back(1); p.go(0); p.row(3); p.act("press select"); shot(F, "On-The-Go list", how("Music", "Playlists", "On-The-Go"), "first song"); p("save list")
    names = ["song 2", "Clear Playlist", "Save Playlist"]
    for n in names: p.row(1); shot(F, f"On-The-Go - {n} selected", how("Music", "Playlists", "On-The-Go"), n)
    p.act("press select"); p("run 1"); shot(F, "Save Playlist opened", how("Music", "Playlists", "On-The-Go", "Save Playlist")); p.row(1); shot(F, "Save Playlist - second row", how("Music", "Playlists", "On-The-Go", "Save Playlist"))
    p.act("press select"); p("run 1.5"); shot(F, "After saving", how("Music", "Playlists", "On-The-Go", "Save Playlist", "Save Playlist"))
    p("load list"); p.row(2); p.act("press select"); shot(F, "Clear Playlist opened", how("Music", "Playlists", "On-The-Go", "Clear Playlist")); p.row(1); shot(F, "Clear Playlist - second row", how("Music", "Playlists", "On-The-Go", "Clear Playlist"))
    p.act("press select"); p("run 1"); shot(F, "After clearing", how("Music", "Playlists", "On-The-Go", "Clear Playlist", "Clear Playlist"))

def search():
    if model != "5.5G": return
    F = "02 Music/Search"; h = how("Music", "Search")
    goto("Music", "Search"); shot(F, "Search - empty", h, "a")
    p("save s"); names = list("bcdefghijklmnopqrstuvwxyz0123456789") + ["delete key", "DONE"]
    for i, n in enumerate(names):
        p("scroll 8", "run .15")
        if n in "bmtuz059" or len(n) > 1: shot(F, f"Letter picker - {n} selected", h + ", turn the wheel", n)
    p("load s", "scroll 8", "run .3", "press select", "run 1"); shot(F, "Results while typing", h + ", choose b", "b"); p("save r")
    p("press select", "run 1"); shot(F, "No Results Found", h + ", choose b twice", "b", "Empty state")
    p("load r", "press menu", "run 1"); shot(F, "After pressing Menu", h + ", choose b, press Menu")
    p("load r");
    for _ in range(len(names) - 1): p("scroll 8", "run .1")
    p("run .3"); shot(F, "DONE selected with results", h, "DONE"); p("press select", "run 1"); shot(F, "Results list", h + ", choose DONE", "first result")
    for i in range(3): p.row(1); shot(F, f"Results list - row {i + 2}", h + ", choose DONE", f"row {i + 2}")
    p.row(12); shot(F, "Results list - end", h + ", choose DONE, scroll to the end")

def now():
    F = "03 Now Playing"; song = how("Music", "Songs", "After the Rain")
    goto("Music", "Songs"); p.act("press select"); shot(F, "Just started", song); p("run 7"); shot(F, "Playing", song); p("save np")
    for i, n in enumerate(["Scrubber", "Full-size artwork", "Rating, none", "Back to progress"]): p("press select", "run .7"); shot(F, n, song + f", press Select {i + 1} time" + "s" * (i > 0))
    p("load np", "press select", "run .4", "scroll 40", "run .3"); shot(F, "Scrubber, moved", song + ", press Select, turn the wheel")
    p("load np", "press select", "run .5", "press select", "run .5", "press select", "run .5")
    for i in range(1, 6):
        for _ in range(12):
            a = p.img(); p("scroll 14", "run .2")
            if p.img().crop((0, 170, 320, 210)).tobytes() != a.crop((0, 170, 320, 210)).tobytes(): break
        shot(F, f"Rating, {i} star" + "s" * (i > 1), song + ", press Select 3 times, turn the wheel")
    p("load np", "scroll 16", "run .3"); shot(F, "Volume", song + ", turn the wheel"); p("scroll 300", "run .3"); shot(F, "Volume, highest", song + ", turn the wheel right"); p("scroll -900", "run .4"); shot(F, "Volume, lowest", song + ", turn the wheel left")
    p("load np", "press play", "run .5"); shot(F, "Paused", song + ", press Play/Pause"); p("run 3"); shot(F, "Paused, later", song + ", press Play/Pause")
    p("load np", "down next", "run 2"); shot(F, "Fast forward", song + ", hold Next"); p("up next", "run .5", "down previous", "run 1.6"); shot(F, "Rewind", song + ", hold Previous"); p("up previous", "run .5")
    p("load np", "press next", "run 3"); shot(F, "Next song", song + ", press Next")
    p("load np", "press menu", "run 1"); shot(F, "Songs list while playing", how("Music", "Songs") + " while a song plays", "After the Rain", "Speaker mark on the current song")
    p("press menu", "run 1"); shot(F, "Music menu while playing", how("Music") + " while a song plays", "Songs"); p("press menu", "run 1"); shot("01 Main Menu", "Main menu while playing", "Main menu while a song plays", "Music", "Now Playing row added")
    p.row(6); shot("01 Main Menu", "Main menu - Now Playing selected", "Main menu while a song plays", "Now Playing")
    p("load np", "switch on", "run .6"); shot(F, "Hold switch on while playing", song + ", Hold switch on"); p("switch off")
    p("load np", "press menu", "run .6", "press menu", "run .6", "press menu", "run .6"); p.row(4); p.act("press select"); p.row(3); p("press select", "run .5", "press select", "run .5"); p.back(1); p.row(2); p.act("press select"); p("run 1.5"); shot(F, "Repeat All", "Settings > Repeat > All, then Now Playing", "", "Repeat mark")
    goto("Settings", "Repeat", enter=False); p("press select", "run .5"); p.back(1); p.row(-4); p.go(0); p.go(3); p.go(0); p("run 1.5"); shot(F, "Repeat One", "Settings > Repeat > One, then play a song")
    goto("Settings", "Shuffle", enter=False); p("press select", "run .5"); p.back(1); p.row(-4); p.go(0); p.go(3); p.go(0); p("run 1.5"); shot(F, "Shuffle", "Settings > Shuffle > Songs, then play a song")
    goto("Shuffle Songs"); p("run 2"); shot(F, "Shuffle Songs from the main menu", how("Shuffle Songs"))

def now2():
    F = "03 Now Playing"
    goto("Music", "Artists", 6); p.row(1); p.act("press select"); p.row(4)
    h = how("Music", "Artists", "The Paper Lanterns", "Harbor Lights", "The Long Way Around the Bay")
    p("press select", "run 1.5"); shot(F + "/Long title scrolling", "Start", h, "", "Titles too long for the line scroll sideways")
    for i in range(14): p("run .5"); shot(F + "/Long title scrolling", f"After {i * .5 + .5:.1f} seconds", h)
    goto("Music", "Artists", 6); p.row(1); p.act("press select"); p.row(1); p.act("press select"); p("run 2")
    h = how("Music", "Artists", "The Paper Lanterns", "Harbor Lights", "Low Tide")
    for i in range(1, 6): p("press select", "run .8"); shot(F + "/Song with lyrics", f"Select pressed {i} times", h + f", press Select {i} times");
    p("press select", "run .5")
    for i in range(6):
        p("press select", "run .5")
        if p.img().getpixel((30, 100)) == (255, 255, 255): pass
    G = F + "/Podcast"; goto("Music", "Podcasts", 0); p("press select", "run 5"); h = how("Music", "Podcasts", "Field Notes Weekly", "The Bridge at Miller Pond"); shot(G, "Playing", h)
    for i, n in enumerate(["Scrubber", "Full-size artwork", "Episode description"]): p("press select", "run .7"); shot(G, n, h + f", press Select {i + 1} times")
    G = F + "/Audiobook"; goto("Music", "Audiobooks"); p("press select", "run 5"); h = how("Music", "Audiobooks", "The Lighthouse Keeper's Almanac"); shot(G, "Playing", h)
    for i, n in enumerate(["Scrubber", "Full-size artwork", "Rating", "Speed, Normal"]): p("press select", "run .7"); shot(G, n, h + f", press Select {i + 1} times")
    p("save sp", "scroll 16", "run .4"); shot(G, "Speed, wheel right", h + ", at Speed turn the wheel"); p("load sp", "scroll -16", "run .4"); shot(G, "Speed, wheel left", h + ", at Speed turn the wheel")
    G = "02 Music/Podcasts"; p.back(1); goto("Music", "Podcasts", 0); p("press select", "run 6"); p.back(1); shot(G, "Episodes, one playing", how("Music", "Podcasts", "Field Notes Weekly"))

def photos():
    F = "04 Photos"
    rows(F, "Photos menu", M["Photos"], ("Photos",))
    goto("Photos", "Photo Library"); shot(F, "Thumbnails", how("Photos", "Photo Library"), "first photo", "Yellow frame marks the selection")
    p("scroll 8", "run .4"); shot(F, "Thumbnails - second photo selected", how("Photos", "Photo Library"), "second photo")
    goto("Photos", "Photo Library"); p.act("press select"); p("run 1"); shot(F, "Full-screen photo, tall", how("Photos", "Photo Library", "first photo"), "", "Artwork made for the sample library")
    p("scroll 8", "run 1"); shot(F, "Full-screen photo, wide", how("Photos", "Photo Library", "first photo") + ", turn the wheel")
    for a in M["Photos"][2:]: goto("Photos", a); shot(F, f"Album {a}", how("Photos", a), "first photo")
    G = F + "/Slideshow Settings"; P = ("Photos", "Slideshow Settings")
    rows(G, "Slideshow Settings", M["Slideshow Settings"], P)
    rows(G, "Time Per Slide", ["Manual", "2 Seconds"], ("Photos", "Slideshow Settings", "Time Per Slide")) if False else None
    goto(*P, "Time Per Slide"); shot(G, "Time Per Slide", how(*P, "Time Per Slide"), "3 Seconds")
    goto(*P, "Music"); shot(G, "Slideshow Music", how(*P, "Music"), "Off")
    pages(G, "Transitions", P + ("Transitions",))
    for n, v in (("Repeat", ["On", "Off"]), ("Shuffle Photos", ["On", "Off"]), ("TV Out", ["Ask", "On", "Off"]), ("TV Signal", ["NTSC", "PAL"])):
        goto(*P, n, enter=False); cycle(G, n, v, how(*P, n))
    G = F + "/Slideshow"
    goto(*P, "TV Out", enter=False); p("press select", "run .5"); p.back(1); p.row(1); p("press play", "run 1.5"); shot(G, "TV Out question", "TV Out set to Ask, then Photo Library, press Play", "", "Dialog, if shown"); p.row(1); shot(G, "TV Out question - second row", "As above")
    goto("Photos", "Photo Library", enter=False); p("press play", "run 2"); h = how("Photos", "Photo Library") + ", press Play/Pause"; shot(G, "First slide", h)
    p("run 5"); shot(G, "Later slide", h); p("press play", "run .3"); shot(G, "Paused", h + ", press Play/Pause again"); p("run 1"); p("press play", "run .3"); shot(G, "Resumed", h); p("press next", "run .4"); shot(G, "Next slide", h + ", press Next"); p("press menu", "run 2"); shot(G, "After Menu", h + ", press Menu")

def videos():
    F = "05 Videos"
    rows(F, "Videos menu", M["Videos"], ("Videos",))
    for path, n, s in ((("Video Playlists",), "Video Playlists", "Videos to Watch"), (("Video Playlists", 0), "Video playlist", "The Paper Boat"), (("Movies",), "Movies", "The Paper Boat"), (("Music Videos",), "Music Videos", "All"), (("Music Videos", 0), "All music videos", "Harbor Lights"), (("TV Shows",), "TV Shows", "Lantern Street"), (("TV Shows", 0), "Episodes", "Pilot"), (("Video Podcasts",), "Video Podcasts, empty", "")):
        goto("Videos", *path); shot(F, n, how("Videos", *path), s, "Empty state" if "empty" in n else "")
    G = F + "/Video Settings"; P = ("Videos", "Video Settings"); N = ["TV Out", "TV Signal", "Widescreen"]
    rows(G, "Video Settings", N, P)
    for i, v in enumerate((["Ask", "On", "Off"], ["NTSC", "PAL"], ["Off", "On"])): goto(*P); p.row(i); cycle(G, N[i], v, how(*P, N[i]))

def clock():
    F = "06 Extras"; rows(F, "Extras menu", M["Extras"], ("Extras",))
    goto("Extras", "Games"); shot(F, "Games menu", how("Extras", "Games"), "Brick", "The games themselves are not part of this set")
    F = "06 Extras/Clock"; P = ("Extras", "Clock")
    rows(F, "Clock", ["California", "New Clock"], P)
    goto(*P, "New Clock"); shot(F, "New Clock - Region", how(*P, "New Clock"), "North America"); p.act("press select"); shot(F, "New Clock - City", how(*P, "New Clock", "North America"), "California"); p.row(9); shot(F, "New Clock - City, scrolled", how(*P, "New Clock", "North America") + ", scrolled down")
    goto(*P, "New Clock"); p.row(-1); p.act("press select"); p.act("press select"); p("run .5"); shot(F, "Two clocks, day and night", how(*P, "New Clock", "Europe", "first city"), "", "The clock face is dark at night")
    p.row(-3); shot(F, "Two clocks, first selected", how(*P)); p.row(3); shot(F, "Two clocks, New Clock selected", how(*P), "New Clock")
    Q = P + ("California",); rows(F, "Clock options", M["California"], Q)
    goto(*Q, "Daylight Saving Time", enter=False); cycle(F, "Daylight Saving Time", ["On", "Off"], how(*Q, "Daylight Saving Time"))
    goto(*Q, "Change City"); shot(F, "Change City - Region", how(*Q, "Change City"), "North America")
    goto(*Q, "Delete This Clock"); shot(F, "Delete Clock - Cancel selected", how(*Q, "Delete This Clock"), "Cancel", "Confirmation"); p.row(1); shot(F, "Delete Clock - Delete selected", how(*Q, "Delete This Clock"), "Delete"); p.act("press select"); p("run .5"); shot(F, "No clocks", how(*Q, "Delete This Clock", "Delete"))
    goto(*Q, "Sleep Timer")
    for n in ["Off", "15 Minutes", "30 Minutes", "60 Minutes", "90 Minutes", "120 Minutes"]: shot(F, f"Sleep Timer - {n} selected", how(*Q, "Sleep Timer"), n); p.row(1)
    goto(*Q, "Sleep Timer"); p.row(1); p.act("press select"); p.back(3); p("run .5"); shot(F, "Main menu with the sleep timer running", how(*Q, "Sleep Timer", "15 Minutes")); p.go(-9); p.go(3); p.go(0); p("run 2"); shot(F, "Now Playing with the sleep timer running", "Sleep timer on, then play a song")
    F = "06 Extras/Alarm Clock"; Q += ("Alarm Clock",)
    goto(*Q); shot(F, "Alarm off", how(*Q), "Alarm"); p("press select", "run .5"); shot(F, "Alarm on", how(*Q, "Alarm"), "Alarm"); p("save al")
    p.row(1); shot(F, "Time selected", how(*Q), "Time"); p.act("press select"); shot(F, "Alarm Time - hour", how(*Q, "Time"), "hour"); p("press select", "run .5"); shot(F, "Alarm Time - minute", how(*Q, "Time"), "minute"); p("scroll 8", "run .4", "press select", "run .5"); shot(F, "Alarm Time - AM or PM", how(*Q, "Time"), "AM"); p("scroll 8", "run .5"); shot(F, "Alarm Time - PM", how(*Q, "Time"), "PM"); p.act("press select"); shot(F, "Alarm set", how(*Q)); p.back(4); shot(F, "Main menu with an alarm set", how(*Q)); p.back(1); p("run 30", "touch", "run .1", "lift", "run 25", "touch", "run .1", "lift")
    for i in range(8): p("run 1.5"); shot(F, f"Alarm going off {i + 1}", "Alarm Clock set for one minute ahead", "", "Whatever is on the screen as the alarm time passes")
    p("load al"); p.row(2); p.act("press select"); shot(F, "Alarm Sound", how(*Q, "Sound"), "Beep")

def pim():
    F = "06 Extras/Contacts"; P = ("Extras", "Contacts"); pages(F, "Contacts", P)
    goto(*P, 0); shot(F, "Contact", how(*P, "Amos Kestrel")); goto(*P, 1); shot(F, "Contact with job and company", how(*P, "Bea Larkin")); goto(*P, 2); shot(F, "Long contact", how(*P, "Felix Dunmore")); p("scroll 60", "run .6"); shot(F, "Long contact, scrolled", how(*P, "Felix Dunmore") + ", turn the wheel")
    F = "06 Extras/Calendars"; P = ("Extras", "Calendars"); rows(F, "Calendars", ["All", "Home", "Work", "To Do", "Alarms"], P)
    cycle(F, "Alarms", ["Silent", "Off", "Beep"], how(*P, "Alarms"))
    goto(*P, 0); shot(F, "Month", how(*P, "All"), "today", "Flags mark days with events"); p("save m"); p("scroll 12", "run .5"); shot(F, "Month - another day selected", how(*P, "All") + ", turn the wheel", "another day"); p("scroll 10", "run .5"); shot(F, "Month - a third day selected", how(*P, "All") + ", turn the wheel"); p.act("press select"); shot(F, "Day", how(*P, "All", "a day"))
    p("load m", "press next", "run 1"); shot(F, "Next month", how(*P, "All") + ", press Next"); p("load m", "press previous", "run 1"); shot(F, "Previous month", how(*P, "All") + ", press Previous")
    p("load m"); p.act("press select"); shot(F, "Day with events", how(*P, "All", "Sep 12"), "Dentist"); p.act("press select"); shot(F, "Event", how(*P, "All", "Sep 12", "Dentist"))
    goto(*P, 2); shot(F, "Month - Work only", how(*P, "Work")); goto(*P, 3); shot(F, "To Do", how(*P, "To Do"), "Buy stamps"); p.act("press select"); shot(F, "To Do Item", how(*P, "To Do", "Buy stamps"))
    F = "06 Extras/Notes"; P = ("Extras", "Notes"); rows(F, "Notes", ["Instructions", "Packing List", "Recipes", "Welcome"], P)
    goto(*P, 0); shot(F, "Instructions", how(*P, "Instructions"), "", "Apple's own note"); goto(*P, 2); shot(F, "Folder", how(*P, "Recipes"), "Harbor Soup"); goto(*P, 3); shot(F, "Note with a link", how(*P, "Welcome"), "link"); p("scroll 30", "run .5"); shot(F, "Note, scrolled", how(*P, "Welcome") + ", turn the wheel")

def watch():
    F = "06 Extras/Stopwatch"; P = ("Extras", "Stopwatch"); h = how(*P, "Timer")
    goto(*P); shot(F, "Stopwatch menu", how(*P), "Timer"); p.act("press select"); shot(F, "Ready - Start selected", h, "Start"); p("scroll 8", "run .3"); shot(F, "Ready - Clear selected", h, "Clear"); p("scroll -8", "run .3")
    p("press select", "run 3.2"); shot(F, "Running - Pause selected", h, "Pause"); p("scroll 8", "run .3"); shot(F, "Running - Lap selected", h, "Lap"); p("press select", "run 2", "press select", "run 2"); shot(F, "Running with laps", h, "Lap")
    p("scroll -8", "run .3", "press select", "run .5"); shot(F, "Paused - Resume selected", h, "Resume"); p("scroll 8", "run .3"); shot(F, "Paused - Done selected", h, "Done"); p.act("press select"); p("run .6"); shot(F, "After Done", h + ", Done")
    if sel(p.img()) is None: p.back(1)
    shot(F, "Log list", how(*P));
    for i in range(3):
        p.row(1); shot(F, f"Log list - row {i + 2}", how(*P))
    p.act("press select"); shot(F, "Last row opened", how(*P)); p.row(1); shot(F, "Last row opened - second row", how(*P)); p.back(1); p.row(-1); p.act("press select"); shot(F, "Session", how(*P)); p("scroll 40", "run .5"); shot(F, "Session, scrolled", how(*P))
    F = "06 Extras/Screen Lock"; P = ("Extras", "Screen Lock"); goto(*P); shot(F, "Before a combination is set", how(*P), "Set Combination"); p.act("press select"); h = how(*P, "Set Combination"); shot(F, "Enter New Code - first digit", h, "digit 1"); p("scroll 30", "run .5"); shot(F, "Enter New Code - dial turned", h + ", turn the wheel", "digit 1")
    for i in range(3): p("press select", "run .6"); shot(F, f"Enter New Code - digit {i + 2}", h, f"digit {i + 2}")
    p("press select", "run 1.5"); shot(F, "Combination set - Turn Screen Lock On", how(*P), "Turn Screen Lock On"); p.row(-1); shot(F, "Combination set - Change Combination", how(*P), "Change Combination"); p("save lk"); p.act("press select"); shot(F, "Change Combination", how(*P, "Change Combination")); p("load lk"); p.row(1)
    p.act("press select"); h = how(*P, "Turn Screen Lock On"); shot(F, "Lock warning - Lock selected", h, "Lock", "Dialog"); p.row(1); shot(F, "Lock warning - Cancel selected", h, "Cancel"); p.row(-1); p.act("press select"); p("run .5"); shot(F, "Enter Code to Unlock", h + ", Lock", "digit 1"); p("press select", "run .4", "press select", "run .4", "press select", "run .4", "press select", "run .15")
    for i in range(6): shot(F, f"Wrong code {i + 1}", h + ", enter the wrong digits", "", "Response to a wrong combination"); p("run .15")
    p("run 1.5"); shot(F, "After a wrong code", h)

def set1():
    F = "07 Settings"; S = "Settings"; rows(F, "Settings menu", M[S], (S,))
    goto(S, "About"); shot(F + "/About", "About - top", how(S, "About"));
    for i in range(3): p.row(6); shot(F + "/About", f"About - scrolled {i + 1}", how(S, "About") + ", turn the wheel")
    for n, v in (("Shuffle", ["Songs", "Albums", "Off"]), ("Repeat", ["One", "All", "Off"]), ("Compilations", ["On", "Off"]), ("Sound Check", ["On", "Off"]), ("Clicker", ["next value", "third value", "fourth value"])):
        goto(S, n, enter=False); shot(F + "/" + n, f"{n} - as it starts", how(S, n), n); cycle(F + "/" + n, n, v, how(S, n))
    G = F + "/Volume Limit"; h = how(S, "Volume Limit"); goto(S, "Volume Limit"); shot(G, "Volume Limit", h); p("scroll -60", "run .5"); shot(G, "Limit lowered", h + ", turn the wheel"); p.act("press select"); p("run 1.2"); shot(G, "Set Combination or Done", h + ", press Select", "", "Dialog"); p.row(1); shot(G, "Second row", h); p.row(-1); p.act("press select"); p("run .8"); shot(G, "Combination", h + ", Set Combination")
    goto(S, "Volume Limit"); p("scroll -60", "run .4"); p.act("press select"); p("run 1"); p.row(1); p.act("press select"); p("run .6"); p.back(1); p.row(-9); p.go(0); p.go(3); p.go(0); p("run 1", "scroll 200", "run .3"); shot(G, "Volume in Now Playing with a limit", "Volume Limit lowered, then turn the wheel in Now Playing")
    G = F + "/Backlight Timer"; goto(S, "Backlight Timer"); p.row(-9)
    for n in ["Off", "2 Seconds", "5 Seconds", "10 Seconds", "15 Seconds", "20 Seconds", "Always On"]: shot(G, f"{n} selected", how(S, "Backlight Timer"), n); p.row(1)
    G = F + "/Brightness"; h = how(S, "Brightness"); goto(S, "Brightness"); shot(G, "Brightness", h); p("scroll -200", "run .5"); shot(G, "Lowest", h); p("scroll 400", "run .5"); shot(G, "Highest", h)
    G = F + "/Audiobooks"; goto(S, "Audiobooks"); p.row(-2)
    for n in ["Slower", "Normal", "Faster"]: shot(G, f"{n} selected", how(S, "Audiobooks"), n); p.row(1)

def set2():
    F = "07 Settings"; S = "Settings"
    pages(F + "/EQ", "EQ", (S, "EQ"))
    G = F + "/Main Menu"; pages(G, "Main Menu", (S, "Main Menu"))
    goto(S, "Main Menu"); p.row(1); p("press select", "run .4"); shot(G, "Playlists turned on", how(S, "Main Menu", "Playlists"), "Playlists"); p.row(1); p("press select", "run .4"); p.row(3); p("press select", "run .4"); p.back(2); shot(G, "Main menu with items added", "Settings > Main Menu, then back");
    goto(S, "Main Menu"); p.row(40); shot(G, "Reset Main Menu selected", how(S, "Main Menu"), "Reset Main Menu"); p.act("press select"); shot(G, "Reset Main Menu - Cancel", how(S, "Main Menu", "Reset Main Menu"), "first row", "Confirmation"); p.row(1); shot(G, "Reset Main Menu - Reset", how(S, "Main Menu", "Reset Main Menu"), "second row")
    G = F + "/Date & Time"; D = (S, "Date & Time"); rows(G, "Date & Time", M["Date & Time"], D)
    goto(*D, "Set Time Zone"); shot(G, "Time Zone - Region", how(*D, "Set Time Zone")); p.act("press select"); shot(G, "Time Zone - City", how(*D, "Set Time Zone", "North America"))
    goto(*D, "Set Date & Time"); h = how(*D, "Set Date & Time")
    for i, n in enumerate(["hour", "minute", "AM or PM", "day", "month", "year"]): shot(G, f"Set Date & Time - {n}", h, n); p("press select", "run .6")
    for n, v in (("Daylight Saving Time", ["On", "Off"]), ("Time", ["24-hour", "12-hour"]), ("Time in Title", ["On", "Off"])): goto(*D, n, enter=False); cycle(G, n, v, how(*D, n))
    goto(*D, "Time", enter=False); p("press select", "run .5"); p.row(-2); p.act("press select"); shot(G, "Set Date & Time, 24-hour", "Time set to 24-hour, then Set Date & Time")
    G = F + "/Contacts"; P = (S, "Contacts")
    for i, n in enumerate(["Sort", "Display"]): goto(*P); p.row(i); shot(G, f"{n} selected", how(*P), n); cycle(G, n, ["Last First", "First Last"], how(*P, n))
    pages(F + "/Language", "Language", (S, "Language")); pages(F + "/Legal", "Legal", (S, "Legal"), limit=14)
    G = F + "/Reset All Settings"; h = how(S, "Reset All Settings"); goto(S, "Reset All Settings"); shot(G, "Cancel selected", h, "Cancel", "Confirmation"); p.row(1); shot(G, "Reset selected", h, "Reset"); p.act("press select"); p("run 2"); shot(G, "After Reset", h + ", Reset", "", "Returns to the language picker")

def langs():
    names = ["English", "Japanese", "Czech", "Danish", "German", "Spanish", "French", "Greek", "Italian", "Hungarian", "Dutch", "Norwegian", "Portuguese", "Russian", "Polish", "Finnish", "Swedish", "Turkish", "Korean", "Simplified Chinese", "Traditional Chinese"]
    F = "08 Languages"
    for i in range(1, 21):
        goto("Settings", "Language"); p.row(i); p.act("press select"); p("run .4"); n = names[i] if i < len(names) else str(i)
        shot(F, f"{i:02d} Settings in language {i}", how("Settings", "Language"), n); p.back(1); shot(F, f"{i:02d} Main menu in language {i}", how("Settings", "Language"), n)

def power():
    F = "09 Power and Start"
    open_pod(menu=False); p("run 8"); a = p.img(); shot(F, "First start, language picker", "First start of a new or reset iPod", "English")
    for i in range(3): p.row(8); shot(F, f"First start, language picker, scrolled {i + 1}", "First start, turn the wheel")
    B = F + "/Battery"; open_pod()
    p("save home", "pin B 0 0", "pin L 3 0")
    for i in range(12): p("run .25"); shot(B, f"Charging, frame {i + 1}", "Connected to power, battery not full", "", "The battery symbol blinks")
    p("load home", "pin L 3 0", "run 3"); shot(B, "Charged, on power", "Connected to power, battery full")
    p("load home", "switch on", "run 1"); shot(F, "Hold switch on, main menu", "Hold switch on"); p("press select", "run .5"); shot(F, "Hold switch on, button pressed", "Hold switch on, press Select")

def battery():
    B = "09 Power and Start/Battery"
    for mv in (4100, 3950, 3850, 3780, 3720, 3680, 3640, 3600, 3560, 3520, 3480, 3430, 3380, 3300):
        open_pod(menu=False, before=(f"battery {mv}",)); p("run 8"); a = p.img(); shot(B, f"Battery at {mv} mV, start", f"Start with the battery at {mv} mV")
        for _ in range(3):
            p("press select", "run 2")
            if p.img().tobytes() != a.tobytes(): break
        p("run 4"); shot(B, f"Battery at {mv} mV", f"Start with the battery at {mv} mV")

def empty():
    F = "10 Empty iPod"; open_pod("empty")
    shot(F, "Main menu", "An iPod with nothing on it", "Music")
    for a in M["Music"]:
        goto("Music", a, enter=False); p("press select", "run .5"); shot(F, f"Music, {a} opened", how("Music", a), "", "Nothing on this iPod"); p("run 1.5"); shot(F, f"Music, {a}, later", how("Music", a))
    goto("Photos"); shot(F, "Photos", how("Photos")); p.row(1); p.act("press select"); shot(F, "Photos, second row opened", how("Photos"))
    for i in range(6): goto("Videos", i); shot(F, f"Videos, {M['Videos'][i]}", how("Videos", M["Videos"][i]))
    for a in ("Contacts", "Calendars", "Notes"): goto("Extras", a); shot(F, a, how("Extras", a))
    goto("Extras", "Calendars", 0); shot(F, "Calendar month", how("Extras", "Calendars", "All")); p.act("press select"); shot(F, "Day without events", how("Extras", "Calendars", "All", "a day")); goto("Extras", "Calendars", 1); shot(F, "Calendars second row", how("Extras", "Calendars"))
    goto("Settings", "About"); shot(F, "About", how("Settings", "About")); goto("Shuffle Songs"); p("run 1"); shot(F, "Shuffle Songs with no songs", how("Shuffle Songs"))

own = {"power", "battery", "empty"}
try:
    if group not in own: open_pod()
    globals()[group]()
    state = "complete"
except Exception:
    state = "stopped early"; traceback.print_exc()
json.dump(index, open(OUT + "/index.json", "w"), indent=1)
print(model, group, state, len(index))
if p: p.quit()
