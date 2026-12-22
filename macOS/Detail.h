// RawLens for macOS, GPL-3.0-only. Shared between C++ and Metal.
// Four-neighbour luma residual, in display levels. Only boost detail where
// opposing samples show a real gradient, suppress weak isolated residuals.
inline int detailDelta(int y, int left, int right, int up, int down,
                       int amount, int threshold, bool smoothNoise) {
    int dx=left-right,dy=up-down;
    int grad=(dx<0?-dx:dx)+(dy<0?-dy:dy);
    int floorN=5+threshold/2+(y<80?3:0);
    int hp=4*y-left-right-up-down;
    int mag=hp<0?-hp:hp;
    int diff=grad-floorN;
    int edge=diff<=0?0:(diff>=floorN?256:diff*256/floorN);
    int clean=0;
    if(smoothNoise && edge<256){
        int range=5*floorN;
        int gate=mag>=range?0:(range-mag)*256/range;
        clean=(mag*(256-edge)*gate*3+524288)/1048576;
    }
    int boost=mag>3 ? ((mag-3)*amount*edge+51200)/102400 : 0;
    int d=(boost>12?12:boost)-clean;
    return hp<0 ? -d:d;
}
