# lev.py MODEL MV: the battery picture of an iPod that starts at this voltage
import sys
from drv import *
model,mv=sys.argv[1],int(sys.argv[2]); fam,fw={"5.5G":("25.1.3","25.6.3"),"5G":("13.1.3","13.6.3")}[model]
p=Pod2(f"{A}/Disks/empty-{model}.img",model,f"{A}/Firmware/iPod_{fam}/Firmware-{fw}"); p(f"battery {mv}"); p.start()
last=None
for i in range(4):
    p("run 40","press menu","run 1"); im=p.img(); c=im.crop((284,0,320,23)).tobytes()
    if c==last: break
    last=c
os.makedirs(f"{T}/set/lev",exist_ok=True); im.save(f"{T}/set/lev/{model}-{mv}.png"); p.quit(); print(model,mv,"settled" if c==last else "moving",i)
