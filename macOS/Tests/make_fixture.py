"""Write a synthetic, uncompressed RGGB DNG with test gradients. No external packages."""
import struct,sys,array
from pathlib import Path
def make(path,w,h,orientation,noisy=False):
    import random
    rng=random.Random(707)
    tags={}
    def tag(i,t,values):
        if t==2: values=values.encode()+b'\0'
        if isinstance(values,bytes): data=values
        else:
            if isinstance(values,int): values=[values]
            data=struct.pack('<'+{1:'B',3:'H',4:'I',5:'I',10:'i'}[t]*len(values),*values)
        tags[i]=(t,len(data)//{1:1,2:1,3:2,4:4,5:8,10:8}[t],data)
    for i,v in [(256,w),(257,h),(273,0),(278,h),(279,w*h*2),(50717,16383)]:tag(i,4,v)
    for i,v in [(258,16),(259,1),(262,32803),(274,orientation),(277,1),(284,1),(33421,[2,2]),(50711,1),(50714,64),(50778,21)]:tag(i,3,v)
    tag(271,2,'RawLens');tag(272,2,'Test Camera');tag(50708,2,'RawLens Test Camera')
    tag(33422,1,[0,1,1,2]);tag(50706,1,[1,4,0,0]);tag(50707,1,[1,1,0,0]);tag(50710,1,[0,1,2])
    tag(50721,10,[v for x in [32404,-15371,-4985,-9693,18760,415,556,-2040,10572] for v in (x,10000)])
    tag(50728,5,[1,2,1,1,2,3])
    if noisy:tag(34855,3,3200)
    def header():
        head=b'II*\0'+struct.pack('<IH',8,len(tags));extra=b''
        offset=14+len(tags)*12
        for k,(t,n,b) in sorted(tags.items()):
            head+=struct.pack('<HHI',k,t,n)
            if len(b)>4:
                head+=struct.pack('<I',offset+len(extra));extra+=b+b'\0'*(len(b)%2)
            else: head+=b.ljust(4,b'\0')
        return head+b'\0'*4+extra
    tag(273,4,len(header()))
    with open(path,'wb') as f:
        f.write(header())
        for y in range(h):
            row=array.array('H')
            for x in range(w):
                c=(x%2)+(y%2)
                v=[int(7200*x/w),int(13000*y/h),int(8500*(1-x/w))][c]
                if x>w*.68 and y>h*.6:v=7000*((x//8+y//8)%2)
                if noisy:
                    level=620 if x<w//2 else 4300
                    v=int(level*[.5,1,2/3][c])+rng.randint(-60,60)
                row.append(v+64)
            row.tofile(f)
if __name__=='__main__':
    p=Path(sys.argv[1]);p.mkdir(parents=True,exist_ok=True)
    for n,o in enumerate([1,6,3,8]):make(p/f'测试 {n+1:02}.dng',962,642,o)
    make(p/'Chroma.dng',768,512,1,True)
    (p/'损坏.dng').write_bytes(b'invalid image file')
