# readme.py stills|demo OUT: the iPod screens behind the README's pictures, from the 5.5G sample disk.
from drv import *
import sys, json
what, OUT = sys.argv[1], sys.argv[2]
os.makedirs(OUT, exist_ok=True)
p = Pod2(A + "/Disks/capture-5.5G.img")
p.start(); p("save home")
def snap(n): p.img(f"{OUT}/{n}.png")
def open_(*rows):
    p("load home")
    for r in rows: p.go(r)

def stills():
    snap("menu")
    open_(0); p.row(2); snap("music")
    open_(0, 2); p.row(2); snap("albums")
    # Artists > The Paper Lanterns > Harbor Lights > Harbor Lights
    open_(0, 1, 6, 1); p.row(2); p.act("press select"); p("run 8"); snap("now-playing")
    p("press select", "run .7", "press select", "run .7"); snap("artwork")
    open_(1, 1); p("scroll 24", "run .5"); snap("photos")
    p.act("press select"); p("run 1"); snap("photo")
    open_(2, 1, 0); p("run 6"); snap("movie")
    open_(3, 0); snap("clock")
    open_(3, 3, 0); snap("calendar")
    for i, g in enumerate(["brick", "music-quiz", "parachute", "solitaire"]):
        open_(3, 1, i); p("run 1.5"); snap(g + "-start"); p("press select", "run 2"); snap(g)
        for k in range(3): p("run 1.5"); snap(f"{g}-{k}")

def demo():
    seq = []
    def rec():
        t = float(p("state").split("seconds ")[1].split()[0]); f = f"{len(seq):04d}"
        p.img(f"{OUT}/{f}.png"); seq.append([t, f, angle[0], pressed[0]])
    angle, pressed = [0], [None]
    def wait(s):
        for _ in range(round(s / .07)): p("run .07"); rec()
    def turn(rows):
        n = 8 if rows > 0 else -8
        for _ in range(abs(rows)):
            a = p.img(); pressed[0] = "turn"; rec()
            for _ in range(4):
                p(f"scroll {n}"); angle[0] += n; rec()
                if p.img() != a: break
        pressed[0] = None
    def click(b="select", s=.6):
        pressed[0] = b; p("down " + b, "run .1"); rec(); p("up " + b); pressed[0] = None; wait(s)
    wait(.8); click(); turn(1); wait(.2); click()
    turn(6); wait(.2); click(); turn(1); wait(.2); click(); turn(2); wait(.3); click(s=3)
    click(s=.4); click(s=2)
    json.dump(seq, open(OUT + "/seq.json", "w"))
    print(len(seq), "frames", seq[-1][0] - seq[0][0], "s")
{"stills": stills, "demo": demo}[what]()
p.quit()
