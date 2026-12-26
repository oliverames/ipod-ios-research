# Drives an emulated iPod through "ipodsim drive". Needs Pillow, and a release build of ipodsim.
# IPODSIM_WORK is where pictures go; firmware and disks come from ~/Library/Application Support/iPodSim.
import subprocess,os,tempfile
from PIL import Image
T=os.environ.get("IPODSIM_WORK", os.path.expanduser("~/Library/Application Support/iPodSim/Capture"))
R=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
A=os.path.expanduser("~/Library/Application Support/iPodSim")
class Pod:
    def __init__(s,disk,model="5.5G",fw=A+"/Firmware/iPod_25.1.3/Firmware-25.6.3"):
        s.p=subprocess.Popen([R+"/.build/release/ipodsim","drive",fw,disk,model],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,bufsize=1)
        while "state " not in s.p.stdout.readline(): pass
    def __call__(s,*c):
        for x in c:
            s.p.stdin.write(x+"\n"); s.p.stdin.flush(); r=s.p.stdout.readline().strip()
            if not r.startswith("ok"): raise Exception(f"{x}: {r}")
        return r
    def img(s,f=None):
        f=f or f"{tempfile.gettempdir()}/ipodsim-{os.getpid()}.png"; s("shot "+f); return Image.open(f).convert("RGB").copy()
    def quit(s): s.p.stdin.write("quit\n"); s.p.stdin.flush(); s.p.wait(10)
def sheet(ims,f,cols=4,scale=1):
    n=len(ims); rows=-(-n//cols); o=Image.new("RGB",(cols*(320*scale+6),rows*(240*scale+6)),(255,0,255))
    for i,m in enumerate(ims): o.paste(m.resize((320*scale,240*scale),0),((i%cols)*(320*scale+6),(i//cols)*(240*scale+6)))
    o.save(f)
def sel(im):
    for r in range(9):
        a=im.getpixel((2,24+r*24+12))
        if a[2]>a[0]+60 and a[2]>150: return r
    return None
class Pod2(Pod):
    def st(s,q=.3,m=4): return s(f"settle {q} {m}")
    def row(s,n):
        for _ in range(abs(n)):
            a=s.img()
            for t in range(4):
                s(f"scroll {8 if n>0 else -8}"); s.st(.12,1)
                if s.img()!=a: break
    def act(s,c,wait=3):
        a=s.img(); s(c)
        for _ in range(int(wait/.1)):
            if s.img()!=a: break
            s("run 0.1")
        s.st(.35,6)
    def go(s,n=0,wait=3): s.row(n); s.act("press select",wait)
    def back(s,n=1):
        for _ in range(n): s.act("press menu")
    def start(s):
        s("run 8"); a=s.img()
        while s.img()==a: s("press select","run 2")
        s("run 3"); s.st(.5,8)
