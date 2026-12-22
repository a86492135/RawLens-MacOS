"""Package the PNG representations as an Apple icon resource."""
from pathlib import Path
import struct, sys
def chunk(name,b):
    return struct.pack('>4sI',name.encode(),8+len(b))+b
sizes={'icp4':16,'icp5':32,'icp6':64,'ic07':128,'ic08':256,'ic09':512,'ic10':1024,'ic11':32,'ic12':64,'ic13':256,'ic14':512}
def image(k,n):
    retina=k in ('ic10','ic11','ic12','ic13','ic14','icp6')
    size=n//2 if retina else n
    file=f'icon_{size}x{size}'+('@2x' if retina else '')+'.png'
    return (Path('.build/Icon.iconset')/file).read_bytes()
Path(sys.argv[1]).write_bytes(chunk('icns',b''.join(chunk(k,image(k,n)) for k,n in sizes.items())))
