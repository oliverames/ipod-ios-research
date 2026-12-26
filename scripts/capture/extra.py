# extra.py MODEL: battery levels and star ratings, added to the set
import sys,json
from drv import *
model=sys.argv[1]; fam,fw={"5.5G":("25.1.3","25.6.3"),"5G":("13.1.3","13.6.3")}[model]; FW=f"{A}/Firmware/iPod_{fam}/Firmware-{fw}"
OUT=f"{T}/set/{model}/extra"; os.makedirs(OUT,exist_ok=True); index=[]
def shot(folder,name,how,im):
    f=f"{len(index):03d}.png"; im.save(f"{OUT}/{f}"); index.append(dict(file=f,folder=folder,name=name,how=how,selected="",note="")); json.dump(index,open(OUT+"/index.json","w"),indent=1)
box=(284,0,320,23)
p=Pod2(f"{A}/Disks/capture-{model}.img",model,FW); p.start(); p("save home")
# stars
p("run .5"); p.act("press select"); p.row(3); p.act("press select"); p("run 1"); p.act("press select"); p("run 6")
p.img(f"{OUT}/_np.png"); p("press select","run .7","press select","run .7","press select","run .7"); a=p.img(); a.save(f"{OUT}/_r0.png")
area=(40,170,280,210); last=a.crop(area).tobytes(); n=0
p("touch")
for i in range(40):
    p("scroll 6","run .15"); im=p.img(); b=im.crop(area).tobytes()
    if b!=last:
        last=b; n+=1; shot("03 Now Playing",f"Rating, {n} star"+"s"*(n>1),"Main menu > Music > Songs, play a song, press Select 3 times, turn the wheel",im); print("star",n,"after",(i+1)*6,flush=True)
        if n==5: break
    if i==39: im.save(f"{OUT}/_rlast.png")
# battery, falling
p("load home"); levels=[]
for mv in range(4200,3250,-50):
    p("load home",f"battery {mv}","run 45","press menu","run 1"); im=p.img(); c=im.crop(box).tobytes()
    if c not in [l[1] for l in levels]: levels.append((mv,c,im)); print("battery",mv,"new look",flush=True)
for i,(mv,c,im) in enumerate(levels): shot("09 Power and Start/Battery",f"Level {i+1}",f"Main menu with the battery at {mv/1000:.2f} V or a little less",im)
p.quit(); print(model,"done",len(levels),"levels",n,"stars")
