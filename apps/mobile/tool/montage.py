import sys
from PIL import Image
# usage: montage.py out.png in1 in2 ... ; crops blank bottom, scales to 0.6, side by side
ims=[]
for f in sys.argv[2:]:
    im=Image.open(f).convert('RGB'); bg=im.getpixel((5,im.height-5))
    px=im.load(); last=0
    for y in range(im.height-1,0,-4):
        if any(px[x,y]!=bg for x in range(0,im.width,6)): last=y; break
    im=im.crop((0,0,im.width,min(im.height,last+30))); ims.append(im.resize((int(im.width*.6),int(im.height*.6))))
H=max(i.height for i in ims); W=sum(i.width for i in ims)+10*len(ims)
o=Image.new('RGB',(W,H),'white'); x=0
for i in ims: o.paste(i,(x,0)); x+=i.width+10
o.save(sys.argv[1])
