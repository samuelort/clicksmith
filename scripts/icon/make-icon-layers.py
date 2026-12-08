#!/usr/bin/env python3
"""Cuts the macOS 26 icon layers (mouse, spark) out of Resources/AppIcon.png for
Resources/AppIcon.icon. Run from the repository root:
    python3 scripts/icon/make-icon-layers.py Resources/AppIcon.icon/Assets
Needs Pillow. The tile is 100-924 px in AppIcon.png and fills the 1024 pt Icon Composer canvas."""
from PIL import Image, ImageFilter, ImageDraw
im=Image.open('Resources/AppIcon.png').convert('RGBA'); px=im.load()
W=1024
def lum(x,y): r,g,b,a=px[x,y]; return r+g+b
# Mouse outline: superellipse caps fitted to the drawing (x 332-691, y 187-807).
import math
cx, a, top, bot = 511.5, 179.5, 187, 807
caps = {"top": (252, 2.5), "bot": (204, 2.3)}
def outline(S):
    pts=[]
    N=400
    for i in range(N+1):  # top cap, left to right
        t=math.pi*(1-i/N); c,sn=math.cos(t),math.sin(t)
        ry,n=caps["top"]
        x=cx+a*math.copysign(abs(c)**(2/n),c); y=top+ry-ry*abs(sn)**(2/n)
        pts.append((x*S,y*S))
    for i in range(N+1):  # bottom cap, right to left
        t=-math.pi*(i/N); c,sn=math.cos(t),math.sin(t)
        ry,n=caps["bot"]
        x=cx+a*math.copysign(abs(c)**(2/n),c); y=bot-ry+ry*abs(sn)**(2/n)
        pts.append((x*S,y*S))
    return pts
S=4
big=Image.new('L',(W*S,W*S),0); ImageDraw.Draw(big).polygon(outline(S),fill=255)
mask=big.filter(ImageFilter.GaussianBlur(S*0.6)).resize((W,W),Image.LANCZOS)
mouse=Image.new('RGBA',(W,W),(0,0,0,0)); mouse.paste(im,(0,0),mask)
sp=Image.new('L',(W,W),0); s=sp.load()
for y in range(170,305):
    for x in range(680,800):
        r,g,b,a=px[x,y]; s[x,y]=int(255*max(0,min(1,((r-b)-22)/55)))
spark=Image.new('RGBA',(W,W),(0,0,0,0)); spark.paste(im,(0,0),sp)
def to_canvas(layer): return layer.crop((100,100,924,924)).resize((1024,1024),Image.LANCZOS)
import sys
out=sys.argv[1]
to_canvas(mouse).save(out+'/mouse.png'); to_canvas(spark).save(out+'/spark.png')
