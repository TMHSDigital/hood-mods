"""Draws the TM graffiti tag used by the tm_graffiti mod.

Usage: python tools/make_tag.py tm_graffiti/replace/assets/Community/Graffiti/tuffd.png [--font PATH]
Needs Pillow (pip install pillow) and the Impact font (default C:/Windows/Fonts/impact.ttf;
on Linux or macOS pass --font, e.g. the msttcorefonts or Microsoft Office copy of impact.ttf).
Output: 1024x1024 RGBA PNG with a transparent background (same size as the game image it replaces).
"""
import argparse,os,sys,random
from PIL import Image,ImageDraw,ImageFont,ImageFilter,ImageChops
ap=argparse.ArgumentParser(description="Draw the TM graffiti tag (1024x1024 RGBA PNG).")
ap.add_argument("out",help="output PNG path, e.g. tm_graffiti/replace/assets/Community/Graffiti/tuffd.png")
ap.add_argument("--font",default="C:/Windows/Fonts/impact.ttf",help="path to impact.ttf (default: %(default)s)")
args=ap.parse_args()
if not os.path.isfile(args.font):
    sys.exit(f"error: font not found: {args.font}\nThe tag needs the Impact font (impact.ttf); pass its path with --font.")
out=args.out; W=H=1024; random.seed(7)
font=ImageFont.truetype(args.font,560)
txt="TM"
# text mask, slightly skewed for style
mask=Image.new("L",(W,H),0); d=ImageDraw.Draw(mask)
bb=d.textbbox((0,0),txt,font=font); tw,th=bb[2]-bb[0],bb[3]-bb[1]
x=(W-tw)//2-bb[0]; y=(H-th)//2-bb[1]-60
d.text((x,y),txt,font=font,fill=255)
mask=mask.transform((W,H),Image.AFFINE,(1,0.18,-90,0,1,0),resample=Image.BICUBIC)
# outline = dilated mask
outline=mask.filter(ImageFilter.MaxFilter(41))
shadow=mask.filter(ImageFilter.MaxFilter(57))
# drips from the outline's bottom edges
drips=Image.new("L",(W,H),0); dd=ImageDraw.Draw(drips)
px=outline.load()
for _ in range(26):
    cx=random.randint(170,850)
    bottom=max((yy for yy in range(H) if px[cx,yy]>128),default=None)
    if bottom is None: continue
    w=random.randint(10,22); L=random.randint(50,220)
    dd.rounded_rectangle([cx-w//2,bottom-20,cx+w//2,bottom+L],radius=w//2,fill=255)
    dd.ellipse([cx-w*0.8,bottom+L-w*0.6,cx+w*0.8,bottom+L+w],fill=255)
outline=ImageChops.lighter(outline,drips)
shadow=ImageChops.lighter(shadow,drips.filter(ImageFilter.MaxFilter(15)))
# fill gradient: hot pink -> orange -> yellow
grad=Image.new("RGBA",(W,H))
g=ImageDraw.Draw(grad)
stops=[(0,(255,40,170)),(0.5,(255,120,20)),(1,(255,235,30))]
for yy in range(H):
    t=yy/H
    for i in range(len(stops)-1):
        a,ca=stops[i];b,cb=stops[i+1]
        if a<=t<=b:
            k=(t-a)/(b-a); c=tuple(int(ca[j]+(cb[j]-ca[j])*k) for j in range(3)); break
    g.line([(0,yy),(W,yy)],fill=c+(255,))
img=Image.new("RGBA",(W,H),(0,0,0,0))
img.paste((10,10,25,255),(0,0),shadow)          # dark back shadow
img.paste((0,230,255,255),(0,0),outline)       # cyan drippy outline
inner=mask.filter(ImageFilter.MinFilter(5))
img.paste(grad,(0,0),inner)                     # gradient fill
# white highlight streaks inside letters
hl=Image.new("L",(W,H),0); hd=ImageDraw.Draw(hl)
for k in range(3):
    hd.line([(220+k*230,330),(300+k*230,300)],fill=255,width=18)
img.paste((255,255,255,255),(0,0),ImageChops.multiply(hl,inner))
# overspray speckle around the outline
sp=Image.new("L",(W,H),0); spd=ImageDraw.Draw(sp)
halo=shadow.filter(ImageFilter.MaxFilter(61)); hp=halo.load(); sh=shadow.load()
for _ in range(9000):
    a,b=random.randint(0,W-1),random.randint(0,H-1)
    if hp[a,b]>0 and sh[a,b]==0:
        r=random.choice([1,1,2,3]); spd.ellipse([a-r,b-r,a+r,b+r],fill=random.randint(120,255))
img.paste((0,230,255,255),(0,0),sp)
img.save(out,optimize=True)
print(img.size,img.mode)
