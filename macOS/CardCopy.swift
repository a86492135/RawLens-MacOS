// RawLens for macOS, GPL-3.0-only.
import Foundation

enum CardCopy {
    struct Failure:LocalizedError {
        let message:String
        init(_ message:String){self.message=message}
        var errorDescription:String? {message}
    }
    static func destination(_ folder:URL,source:URL) throws -> URL {
        let dest=folder.standardizedFileURL.resolvingSymlinksInPath()
        let origin=source.standardizedFileURL.resolvingSymlinksInPath()
        let input=try origin.resourceValues(forKeys:[.volumeURLKey,.volumeIsRemovableKey,.volumeIsInternalKey])
        let output=try dest.resourceValues(forKeys:[.volumeURLKey,.isDirectoryKey])
        guard output.isDirectory==true,let a=input.volume,let b=output.volume else{
            throw Failure("无法确认磁盘位置，请重新选择目标文件夹。")
        }
        let external=input.volumeIsRemovable==true || input.volumeIsInternal==false || a.path.hasPrefix("/Volumes/")
        if external && a.standardizedFileURL.path==b.standardizedFileURL.path {
            throw Failure("请选择来源存储卡以外的磁盘。")
        }
        var relation=FileManager.URLRelationship.other
        try FileManager.default.getRelationship(&relation,ofDirectoryAt:origin,toItemAt:dest)
        guard relation == .other else{throw Failure("请选择原片文件夹以外的位置。")}
        return dest
    }

    static func target(in parent:URL,name:String) throws -> URL {
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty,!clean.hasPrefix("."),clean.utf8.count<=255,
              clean.rangeOfCharacter(from:CharacterSet(charactersIn:"/:").union(.controlCharacters))==nil
        else{throw Failure("请填写有效的文件夹名称，不能以点开头，也不能包含 / 或 : 。")}
        let target=parent.appendingPathComponent(clean,isDirectory:true)
        guard !FileManager.default.fileExists(atPath:target.path) else{throw Failure("同名文件或文件夹已存在，请换一个名称。")}
        return target
    }

    // Snapshot the selection before presenting the panels. The original files and
    // marks are never edited, even if a drive is disconnected partway through.
    static func run(_ files:[URL],source:URL,parent:URL,name:String,
                    progress:(Int)->Void) throws -> URL {
        guard !files.isEmpty else{throw Failure("没有已保留的照片。")}
        let destination=try destination(parent,source:source)
        let folder=try target(in:destination,name:name)
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
        for (index,file) in files.enumerated() {
            let partial=folder.appendingPathComponent("."+UUID().uuidString+".partial")
            do {
                let info=try file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
                guard info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize else{
                    throw Failure("无法读取原片。")
                }
                try fm.copyItem(at:file,to:partial)
                let copied=try partial.resourceValues(forKeys:[.fileSizeKey])
                guard copied.fileSize==size else{throw Failure("副本大小与原片不符。")}
                try fm.moveItem(at:partial,to:folder.appendingPathComponent(file.lastPathComponent))
                progress(index+1)
            }catch{
                try? fm.removeItem(at:partial)
                throw Failure("已完成 \(index) / \(files.count) 张。已复制的照片保留在 \(folder.path)。\n\(file.lastPathComponent)  \(error.localizedDescription)")
            }
        }
        return folder
    }
}
