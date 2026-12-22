import AppKit
@main enum Test {
    static func main() throws {
        let dir=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/fixtures")
        let sample=dir.appendingPathComponent("测试 01.dng")
        let tsv=dir.appendingPathComponent(UUID().uuidString+".tsv")
        let m=Marks(file:tsv)
        try m.set(Mark(stars:5,keep:true),for:sample)
        let next=Marks(file:tsv)
        precondition(next[sample]==Mark(stars:5,keep:true))
        try next.set(Mark(stars:3,keep:false),for:sample)
        precondition(Marks(file:tsv)[sample]==Mark(stars:3,keep:false))
        try FileManager.default.removeItem(at:tsv)
        print("PASS atomic TSV and independent mark persistence")
        let cancelled=RLRequest()
        cancelled.cancel()
        precondition(cancelled.decode(sample.path,settings:Options().settings).image == nil)
        precondition(RLRequest().decode(sample.path,settings:Options().settings).image != nil)
        print("PASS cancelled request is isolated from subsequent decode")
        let q=OperationQueue()
        q.maxConcurrentOperationCount=2
        for n in 1...4 {
            q.addOperation {
                let file=dir.appendingPathComponent("测试 0\(n).dng")
                let thumb=thumbnail(file,edge:290)
                precondition(thumb != nil && max(thumb!.width,thumb!.height)==290)
                precondition((thumb!.width>thumb!.height)==(n%2==1))
                let full=Photo(file,Options())
                precondition(full.image != nil && full.hist.count==1024)
                print("PASS worker thread DNG \(n), thumbnail \(thumb!.width) × \(thumb!.height)")
            }
        }
        q.waitUntilAllOperationsAreFinished()
        let png=Photo(URL(fileURLWithPath:"../docs/RawLens.png"),Options())
        precondition(png.image?.width==256 && png.hist.count==1024)
        print("PASS ImageIO")
    }
}
