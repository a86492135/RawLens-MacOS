import AppKit

@main enum GeometryTest {
    static func main(){
        for count in [0,1,8,919,1300,10000] {
            for width:CGFloat in [1, 113, 445, 912, 4096] {
                let strip=FilmstripLayout(count:count,width:width)
                for i in 0..<count {
                    let visible=strip.visible(at:strip.centered(on:i))
                    precondition(visible.contains(i) && visible.count <= Int(ceil(width/113))+5)
                }
                precondition(strip.visible(at:-100).lowerBound==0)
                precondition(strip.visible(at:strip.total+200).upperBound==count)
            }
        }
        print("PASS bounded filmstrip, 0...10000 files, first/last, overscroll and resizing")
        let center=CGPoint(x:0.5,y:0.5)
        let burst=CGSize(width:8256,height:5504)
        for edge in [288,1872] {
            let short=edge*2/3
            precondition(PhotoGeometry.temporarySize(CGSize(width:edge,height:short),reference:burst)==burst)
            let rotated=PhotoGeometry.temporarySize(CGSize(width:short,height:edge),reference:burst)
            precondition(rotated.width==burst.height && rotated.height==burst.width)
        }
        var n=0
        for scale:CGFloat in [1,2]{
            for pixels in [CGSize(width:8256,height:5504),CGSize(width:4000,height:6000),CGSize(width:200,height:125)]{
                let g=PhotoGeometry(size:CGSize(width:992,height:701),image:pixels,backing:scale)
                let focusBox=g.focusRect(CGRect(x:0.1,y:0.25,width:0.2,height:0.1),scale:0.5)
                precondition(abs(focusBox.midX-0.2*pixels.width)<1e-6 && abs(focusBox.midY-0.7*pixels.height)<1e-6)
                precondition(abs(focusBox.width-0.2*pixels.width)<1e-6 && abs(focusBox.height-0.1*pixels.height)<1e-6)
                let point=g.focusRect(CGRect(origin:center,size:.zero),scale:0.5)
                precondition(point.width==40 && point.height==40)
                let r=g.rect(nil,center)
                let target=g.inspectionZoom
                precondition(g.limit(target)==target)
                precondition(g.fit<1 ? target==1 : target==g.fit*2)
                let inspected=g.rect(target,center)
                if target==1 {
                    precondition(inspected.width*scale==pixels.width)
                    for focus in [CGPoint.zero,center,CGPoint(x:1,y:1)]{
                        let v=g.rect(target,focus)
                        let area=g.detailArea(v,padding:0)!
                        precondition(area.crop.maxY+area.layer.minY==pixels.height)
                        precondition(area.crop.minX==area.layer.minX)
                        precondition(CGRect(origin:.zero,size:pixels).contains(area.crop))
                        if focus == .zero {precondition(area.layer.minX==0 && area.crop.maxY==pixels.height)}
                        if focus.x==1 {precondition(area.layer.maxX==pixels.width && area.crop.minY==0)}
                    }
                }
                precondition(g.rect(nil,g.anchor(from:inspected,at:.zero,to:nil))==r)
                precondition(r.width<=992.001 && r.height<=701.001)
                precondition(abs(r.width-992)<0.001 || abs(r.height-701)<0.001)
                precondition(g.limit(g.fit*0.99)==nil && g.limit(g.fit)==nil)
                let p=CGPoint(x:470,y:354)
                let z=g.limit(g.fit*3)!
                let c=g.anchor(from:r,at:p,to:z)
                let next=g.rect(z,c)
                precondition(abs((p.x-r.minX)/r.width-(p.x-next.minX)/next.width)<0.0001)
                precondition(abs((p.y-r.minY)/r.height-(p.y-next.minY)/next.height)<0.0001)
                for i in 1...5000{
                    let zz=g.limit(CGFloat(i%350)*0.07)
                    let drag=CGPoint(x:CGFloat(i%21)-10,y:CGFloat(i%13)-6)
                    let a=g.rect(zz,g.constrained(zz,drag))
                    precondition(a.width+0.001>=r.width && a.height+0.001>=r.height)
                    if a.width>992{precondition(a.minX<=0.001 && a.maxX>=991.999)}
                    if a.height>701{precondition(a.minY<=0.001 && a.maxY>=700.999)}
                    n+=1
                }
            }
        }
        print("PASS \(n) viewport cases, anchor, fit and pan limits")
    }
}
