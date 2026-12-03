import sys
from PIL import Image
out=sys.argv[1]; fs=sys.argv[2:]
ims=[Image.open(f) for f in fs]
s=Image.new('RGB',(sum(i.width for i in ims),max(i.height for i in ims)));x=0
for i in ims: s.paste(i,(x,0));x+=i.width
s.save(out)
