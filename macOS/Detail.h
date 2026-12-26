// RawLens for macOS, GPL-3.0-only. Shared between C++ and Metal.
// A thin ridge has zero gradient across its centre. Require support from
// both ends of a three-pixel segment before preserving it as texture.
inline int ridgeSupport(int x,int a,int b) {
    if(x<0){x=-x;a=-a;b=-b;}
    int side=a<b?a:b;
    return side<=0 ? 0 : (x<side?x:side);
}
inline int detailDelta(int y, int left, int right, int up, int down,
                       int amount, int threshold, bool smoothNoise, int ridge=0, int diagonalOffset=0) {
    int dx=left-right,dy=up-down;
    int grad=(dx<0?-dx:dx)+(dy<0?-dy:dy);
    int floorN=5+threshold/2+(y<80?3:0);
    int hp=4*y-left-right-up-down;
    int mag=hp<0?-hp:hp;
    if(ridge>grad)grad=ridge;
    int diff=grad-floorN;
    int edge=diff<=0?0:(diff>=floorN?256:diff*256/floorN);
    int clean=0;
    if(smoothNoise && edge<256){
        // Include the four diagonals at low weight only where both
        // neighbourhoods agree. Sharpening still uses the original ridge.
        int distanceToCorners=diagonalOffset<0?-diagonalOffset:diagonalOffset;
        int residual=hp+(distanceToCorners<3*floorN ? diagonalOffset/3 : 0);
        int noise=residual<0?-residual:residual;
        int range=5*floorN+floorN/2;
        int gate=noise>=range?0:(range-noise)*256/range;
        // Suppress 13/16 of the gated residual, up from 12/16.
        // At a coherent edge the gate closes before sharpening.
        clean=(noise*(256-edge)*gate*13+2097152)/4194304;
        if(residual<0)clean=-clean;
    }
    int boost=mag>3 ? ((mag-3)*amount*edge+51200)/102400 : 0;
    // Limit halos on hard transitions and retain low-contrast line pairs.
    int cap=mag<96?12:(mag>192?6:12-(mag-96)/16);
    int d=boost>cap?cap:boost;
    return (hp<0 ? -d:d)-clean;
}

inline int textureDelta(int y,int l,int r,int u,int d,int ul,int ur,int dl,int dr,
                        int amount,int threshold,bool smoothNoise) {
    int h=ridgeSupport(2*y-u-d,2*l-ul-dl,2*r-ur-dr);
    int v=ridgeSupport(2*y-l-r,2*u-ul-ur,2*d-dl-dr);
    // A fine diagonal (e.g. an aircraft edge) can be flat across both axes.
    // Demand support in both directions along the line, rejecting isolated dots.
    int diag=ridgeSupport(4*y-l-r-u-d,2*ul-l-u,2*dr-r-d);
    int anti=ridgeSupport(4*y-l-r-u-d,2*ur-r-u,2*dl-l-d);
    int support=h>v?h:v;
    if(diag>support)support=diag;
    if(anti>support)support=anti;
    return detailDelta(y,l,r,u,d,amount,threshold,smoothNoise,support,l+r+u+d-ul-ur-dl-dr);
}
