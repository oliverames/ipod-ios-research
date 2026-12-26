# folder.py: builds "~/Desktop/iPod MODEL Screens" from the captured set
import json,glob,os,sys,csv,subprocess,re
from PIL import Image
import shutil
NAMES={"Limit lowered":"Volume lowered","Second row":"Done selected","Set Combination or Done":"Set Combination selected","Wrong code 3":"Wrong code","Battery at 4100 mV, start":"First start, full battery","Battery at 4100 mV":"Main menu, full battery"}
for m in ("5.5G","5G"):
    out=os.path.expanduser(f"~/Desktop/iPod {m} Screens"); [shutil.rmtree(out+"/"+x,ignore_errors=True) for x in ("Screens","Elements")]; os.makedirs(out,exist_ok=True); rows=[]; seen={}
    for j in sorted(glob.glob(f"set/{m}/*/index.json")):
        for e in json.load(open(j)):
            if "About" in e["folder"]+e["name"]: continue
            im=Image.open(os.path.dirname(j)+"/"+e["file"]).convert("RGB"); k=im.tobytes()
            if k in seen or im.size!=(320,240): continue
            d=f"{out}/Screens/{e['folder']}"; os.makedirs(d,exist_ok=True); n=re.sub(r"[/:]","-",NAMES.get(e["name"],e["name"]))
            if n.startswith("Select pressed"): n=n.replace("1 times","once").replace("2 times","twice")
            if m=="5G" and e["folder"].endswith("/Brightness") and n=="Brightness": n="Highest"
            i=2; b=n
            while os.path.exists(f"{d}/{n}.png") and (e["folder"],n) in seen.values(): n=f"{b} {i}"; i+=1
            seen[k]=(e["folder"],n); im.save(f"{d}/{n}.png"); im.resize((1280,960),0).save(f"{d}/{n} @4x.png"); rows.append([e["folder"],n,e["how"],e["selected"],e["note"]])
    rows.sort()
    with open(out+"/Screens.csv","w",newline="") as f: w=csv.writer(f); w.writerow(["Folder","Name","How to reach it","Selected","Note"]); w.writerows(rows)
    r=subprocess.run([sys.executable,os.path.join(os.path.dirname(os.path.abspath(__file__)),"elements.py"),m,out],capture_output=True,text=True).stdout.split("\n"); el=list(csv.DictReader(open(out+"/Elements.csv"))); sec={}
    for x in el: sec.setdefault(x["Section"][3:],[]).append(x["Name"])
    year={"5.5G":"2006, 5.5 generation","5G":"2005, 5th generation"}[m]
    t=f"# iPod ({year}): screens and interface pieces\n\nEvery picture is what Apple's own iPod software drew, captured from a simulated iPod. Nothing is redrawn. The songs, photos and contacts are made-up samples.\n\n- Each picture comes at its real size (screens are 320 x 240) and at exactly four times the size, marked @4x.\n- `Elements.csv` gives each piece's size, position, margins, main colors and the screens it appears on.\n- `Screens.csv` says how to reach each screen.\n\n## Included\n\n"
    t+="".join(f"- [x] {k}: {'; '.join(v)}\n" for k,v in sec.items())
    t+=f"- [x] Screens: {len(rows)}\n\n## Not captured yet\n\n"
    miss=[x.strip() for x in r if "/" in x and "missing" not in x]
    if miss: t+="".join(f"- [ ] {x[3:]}\n" for x in miss)
    t+="- [ ] Check marks\n- [ ] Waiting and syncing indicators\n- [ ] Game screens\n- [ ] Movie controls\n- [ ] The About screen, left out because it shows a serial number\n- [ ] The rest of the menus and settings\n"
    if m=="5G": t+="\nThis model has no Search, so those pieces are only in the 5.5 generation set.\n"
    open(out+"/Read Me.md","w").write(t); print(m,len(rows),"screens",len(el),"pieces; missing",miss)
