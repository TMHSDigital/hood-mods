"""Draws the graffiti tag used by the graffiti mods (drip_graffiti, chrome_graffiti, neon_graffiti).

Usage: python tools/make_tag.py <out.png> [--style classic|chrome|neon] [--font PATH]
  classic (default): drip_graffiti/replace/assets/Community/Graffiti/tuffd.png
  chrome:            chrome_graffiti/replace/assets/Community/Graffiti/tuffd.png
  neon:              neon_graffiti/replace/assets/Community/Graffiti/tuffd.png
Which style each mod uses is listed in tools/graffiti_styles.json.
Needs Pillow (pip install pillow) and the Impact font (default C:/Windows/Fonts/impact.ttf;
on Linux or macOS pass --font, e.g. the msttcorefonts or Microsoft Office copy of impact.ttf).
Output: 1024x1024 RGBA PNG with a transparent background (same size as the game image it replaces).
"""
import argparse,os,sys,random
from PIL import Image,ImageDraw,ImageFont,ImageFilter,ImageChops
# Colours per style. Shapes, drips and speckle come from the same seeded random
# sequence in every style, so only the colours differ. Don't change a style once
# its mod is released: each committed image is checked against it pixel for pixel.
STYLES={
    "classic":{  # hot pink -> orange -> yellow fill, cyan outline, near-black shadow
        "fill":[(0,(255,40,170)),(0.5,(255,120,20)),(1,(255,235,30))],
        "outline":(0,230,255),"shadow":(10,10,25),"highlight":(255,255,255),"speckle":(0,230,255)},
    "chrome":{   # bright silver -> steel fill, hot magenta outline, deep purple shadow
        "fill":[(0,(250,250,255)),(0.45,(175,185,200)),(0.55,(120,130,150)),(1,(215,220,235))],
        "outline":(255,30,170),"shadow":(35,5,50),"highlight":(255,255,255),"speckle":(255,30,170)},
    "neon":{     # electric blue -> violet fill, acid green outline, near-black shadow, lime speckle
        "fill":[(0,(30,200,255)),(0.5,(60,90,255)),(1,(170,40,255))],
        "outline":(120,255,40),"shadow":(8,6,20),"highlight":(220,250,255),"speckle":(190,255,60)},
}
ap=argparse.ArgumentParser(description="Draw the graffiti tag (1024x1024 RGBA PNG).")
ap.add_argument("out",help="output PNG path, e.g. drip_graffiti/replace/assets/Community/Graffiti/tuffd.png")
ap.add_argument("--style",choices=sorted(STYLES),default="classic",help="colour style (default: %(default)s)")
ap.add_argument("--font",default="C:/Windows/Fonts/impact.ttf",help="path to impact.ttf (default: %(default)s)")
args=ap.parse_args()
if not os.path.isfile(args.font):
    sys.exit(f"error: font not found: {args.font}\nThe tag needs the Impact font (impact.ttf); pass its path with --font.")
out=args.out; st=STYLES[args.style]; W=H=1024; random.seed(7)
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
# fill gradient from the style's stops
grad=Image.new("RGBA",(W,H))
g=ImageDraw.Draw(grad)
stops=st["fill"]
for yy in range(H):
    t=yy/H
    for i in range(len(stops)-1):
        a,ca=stops[i];b,cb=stops[i+1]
        if a<=t<=b:
            k=(t-a)/(b-a); c=tuple(int(ca[j]+(cb[j]-ca[j])*k) for j in range(3)); break
    g.line([(0,yy),(W,yy)],fill=c+(255,))
img=Image.new("RGBA",(W,H),(0,0,0,0))
img.paste(st["shadow"]+(255,),(0,0),shadow)     # dark back shadow
img.paste(st["outline"]+(255,),(0,0),outline)   # drippy outline
inner=mask.filter(ImageFilter.MinFilter(5))
img.paste(grad,(0,0),inner)                     # gradient fill
# highlight streaks inside letters
hl=Image.new("L",(W,H),0); hd=ImageDraw.Draw(hl)
for k in range(3):
    hd.line([(220+k*230,330),(300+k*230,300)],fill=255,width=18)
img.paste(st["highlight"]+(255,),(0,0),ImageChops.multiply(hl,inner))
# overspray speckle around the outline
sp=Image.new("L",(W,H),0); spd=ImageDraw.Draw(sp)
halo=shadow.filter(ImageFilter.MaxFilter(61)); hp=halo.load(); sh=shadow.load()
for _ in range(9000):
    a,b=random.randint(0,W-1),random.randint(0,H-1)
    if hp[a,b]>0 and sh[a,b]==0:
        r=random.choice([1,1,2,3]); spd.ellipse([a-r,b-r,a+r,b+r],fill=random.randint(120,255))
img.paste(st["speckle"]+(255,),(0,0),sp)
img.save(out,optimize=True)
print(img.size,img.mode)
