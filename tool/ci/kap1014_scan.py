#!/usr/bin/env python3
# Usage: probe_scan5.py film outdir crop_x ref_index
# Probe 3's panel (meetings over the empty state): crops every recorded frame
# at x=crop_x, takes a settled panel frame as reference, counts openings by the
# "Meetings today" header and tab bar, and flags panel frames whose meeting
# rows or empty-state text differ from it.
import glob, os, shutil, subprocess, sys
from PIL import Image, ImageChops, ImageStat
film, out, cx, ref = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
subprocess.run(['ffmpeg','-v','error','-i',film,'-vf',f'crop=370:490:{cx}:32','-fps_mode','passthrough',f'{out}/f_%06d.png'],check=True)
pts=[float(x.strip(',')) for x in subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','frame=pts_time','-of','csv=p=0',film],capture_output=True,text=True).stdout.split()]
fs=sorted(glob.glob(f'{out}/f_*.png'))
def d(a,b): return ImageStat.Stat(ImageChops.difference(a,b)).mean[0]
top=lambda im: im.crop((10,5,360,30))
rows=lambda im: im.crop((10,40,360,170))
empty=lambda im: im.crop((10,295,300,470))
R=Image.open(fs[ref]).convert('L')
runs=[];cur=None;flag=[];mx=[]
for k,f in enumerate(fs):
    im=Image.open(f).convert('L')
    if d(top(im),top(R))<4:
        if cur is None: cur=[k,k]
        cur[1]=k
        s=max(d(rows(im),rows(R)),d(empty(im),empty(R))); mx.append(s)
        if s>1.0: flag.append((os.path.basename(f),round(pts[k],3),round(s,2)))
    elif cur: runs.append(cur);cur=None
if cur: runs.append(cur)
print('frames',len(fs),'openings',len(runs),[b-a+1 for a,b in runs])
print('panel frames',len(mx),'max diff',round(max(mx),3),'over 0.3',sum(x>0.3 for x in mx))
print('flagged',len(flag),flag[:40])
