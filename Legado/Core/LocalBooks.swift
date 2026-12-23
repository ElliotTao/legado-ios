import Foundation
import Fuzi
import SwiftSoup
import ZIPFoundation

enum LocalBooks {
    static func decode(_ bytes:Data,charset:String="") throws ->String {
        var choices:[String.Encoding]=[]
        if bytes.starts(with:[0xff,0xfe]) || bytes.starts(with:[0xfe,0xff]) {choices.append(.utf16)}
        if !charset.isEmpty {
            let code=CFStringConvertIANACharSetNameToEncoding(charset as CFString)
            if code != kCFStringEncodingInvalidId {choices.append(.init(rawValue:CFStringConvertEncodingToNSStringEncoding(code)))}
        }
        choices.append(.utf8)
        for code in [CFStringEncodings.GB_18030_2000,.big5] {
            choices.append(.init(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(code.rawValue))))
        }
        for encoding in choices {
            if let text=String(data:bytes,encoding:encoding) {return text.trimmingCharacters(in:CharacterSet(charactersIn:"\u{FEFF}"))}
        }
        throw Problem("无法识别文本编码")
    }
    static func txt(_ data:Data,name:String)throws ->(ShelfItem,[String:String]) {
        let text=try decode(data).replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").trimmed
        guard !text.isEmpty else {throw Problem("文件没有内容")}
        let regex=try NSRegularExpression(pattern:#"(?im)^[ \t　]*(?:第[零〇一二三四五六七八九十百千万两0-9０-９]+[章节回卷部篇集]|chapter\s+\d+|序章|楔子|尾声|前言)[^\n]{0,54}$"#)
        let matches=regex.matches(in:text,range:NSRange(text.startIndex...,in:text))
        var chapters=[Chapter](),bodies=[String:String]()
        func add(_ title:String,_ body:String) {
            var remaining=body.trimmed[...]
            var part=1
            repeat {
                let prefix=remaining.prefix(12000)
                let end=prefix.count==12000 ? prefix.lastIndex(of:"\n") ?? prefix.endIndex:prefix.endIndex
                let actual=end==remaining.startIndex ? prefix.endIndex:end
                let url="txt:\(chapters.count)"
                chapters.append(Chapter(title:title+(part==1 ? "":" · \(part)"),url:url))
                bodies[url]=String(remaining[..<actual]).trimmed
                remaining=remaining[actual...].drop(while:{$0=="\n"})
                part+=1
            } while !remaining.isEmpty
        }
        let ns=text as NSString
        if matches.isEmpty {add(name,text)}
        else if let first=matches.first,first.range.location>0 {add("序",ns.substring(to:first.range.location))}
        for (i,match) in matches.enumerated() {
            let start=NSMaxRange(match.range),end=i+1<matches.count ? matches[i+1].range.location:ns.length
            add(ns.substring(with:match.range).trimmed,ns.substring(with:NSRange(location:start,length:end-start)))
        }
        var book=Book(name:name);book.update(chapters)
        return (ShelfItem(book:book,chapters:chapters),bodies)
    }
    static func cleanHTML(_ html:String,base:String) throws ->String {
        let doc=try SwiftSoup.parse(html)
        try doc.select("style,script,noscript").remove()
        for img in try doc.select("img,image") {
            let link=try img.attr("src").or(img.attr("xlink:href")).or(img.attr("href")).absolute(base)
            if !link.isEmpty { try img.before(TextNode("\n[[img:\(link)]]\n","")) }
        }
        for el in try doc.select("p,div,br,h1,h2,h3,li,section") {_ = try el.after(TextNode("\n",""))}
        return try (doc.body() ?? doc).text(trimAndNormaliseWhitespace:false).replace(#"[ \t]*\n\s*"#,with:"\n").trimmed
    }
    static func unpack(_ file:URL,into dir:URL)throws {
        let archive=try Archive(url:file,accessMode:.read)
        var remaining:UInt64=600*1024*1024
        for entry in archive where entry.type == .file {
            guard !entry.path.hasPrefix("/"), !entry.path.split(separator:"/").contains(".."),entry.uncompressedSize<=remaining else {throw Problem("压缩包路径或大小异常")}
            remaining-=entry.uncompressedSize
            let url=dir.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let crc=try archive.extract(entry,to:url)
            guard crc==entry.checksum else {throw Problem("文件校验失败")}
        }
    }
    static func epub(_ url:URL,root:URL)throws ->(ShelfItem,[String:String]) {
        var book=Book(name:url.deletingPathExtension().lastPathComponent)
        let dir=root.appendingPathComponent(book.id,isDirectory:true)
        try unpack(url,into:dir)
        func local(_ path:String,base:URL)throws -> URL {
            guard let result=URL(string:path,relativeTo:base)?.absoluteURL.standardizedFileURL,result.isFileURL,result.path.hasPrefix(dir.standardizedFileURL.path+"/") else {throw Problem("EPUB 文件路径无效")}
            return result
        }
        let container=try XMLDocument(data:Data(contentsOf:dir.appendingPathComponent("META-INF/container.xml")))
        guard let path=container.xpath("//*[local-name()='rootfile']").first?["full-path"] else {throw Problem("缺少 EPUB 容器")}
        let opf=try local(path,base:dir)
        let xml=try XMLDocument(data:Data(contentsOf:opf))
        book.name=xml.xpath("//*[local-name()='title']").first?.stringValue.or(book.name) ?? book.name
        book.author=xml.xpath("//*[local-name()='creator']").first?.stringValue ?? ""
        let coverID=xml.xpath("//*[local-name()='meta' and @name='cover']").first?["content"]
        var manifest=[String:String]()
        for item in xml.xpath("//*[local-name()='manifest']/*[local-name()='item']") {
            guard let id=item["id"],let href=item["href"] else {continue}
            manifest[id]=href
            if id==coverID || item["properties"]=="cover-image" {book.cover="epub:"+href.absolute("https://local/\(path)").replacingOccurrences(of:"https://local/",with:"")}
        }
        var chapters=[Chapter](),bodies=[String:String]()
        for item in xml.xpath("//*[local-name()='spine']/*[local-name()='itemref']") {
            guard let id=item["idref"],let href=manifest[id] else {continue}
            let file=try local(href,base:opf)
            let html=try decode(Data(contentsOf:file))
            let doc=try SwiftSoup.parse(html)
            let name=try doc.select("h1,h2,h3").first()?.text() ?? doc.title()
            let body=try cleanHTML(html,base:file.absoluteString).replacingOccurrences(of:dir.absoluteString,with:"epub:")
            let key="epub:\(id)"
            chapters.append(Chapter(title:name.or("第 \(chapters.count+1) 章"),url:key))
            bodies[key]=body
        }
        guard !chapters.isEmpty else {throw Problem("缺少 EPUB 章节")}
        book.update(chapters)
        return (ShelfItem(book:book,chapters:chapters),bodies)
    }
    static func filtered(_ text:String,book:Book,rules:[Config],title:Bool=false)->String {
        var output=text
        for config in rules where config.enabled {
            let d=config.data
            guard d.flag(title ? "scopeTitle":"scopeContent",!title) else {continue}
            func matches(_ scope:String)->Bool { scope.components(separatedBy:",").contains{!$0.isEmpty && [$0].contains(where:{$0==book.name || $0==book.source || $0==book.url || "bookSource:"+$0==book.source})} }
            if (!d.str("scope").isEmpty && !matches(d.str("scope"))) || matches(d.str("excludeScope")) {continue}
            output=output.replacingOccurrences(of:d.str("pattern"),with:d.str("replacement"),options:d.flag("isRegex") ? .regularExpression:[])
        }
        return output
    }
}

