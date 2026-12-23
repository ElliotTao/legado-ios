import Foundation
import ZIPFoundation

extension Book {
    static func fromAndroid(_ value:Object) -> Book? {
        let name=value.str("name").trimmed
        guard !name.isEmpty else { return nil }
        let origin=value.str("origin")
        let source=origin == "loc_book" || origin.hasPrefix("loc_book::") ? "" : origin
        var book=Book(
            name:name,
            author:value.str("author"),
            cover:value.str("customCoverUrl").or(value.str("coverUrl")),
            summary:value.str("customIntro").or(value.str("intro")),
            source:source,
            url:value.str("bookUrl"),
            toc:value.str("tocUrl"),
            group:value.str("customTag"),
            index:max(0, Int(value.str("durChapterIndex")) ?? value["durChapterIndex"] as? Int ?? 0),
            offset:max(0, Int(value.str("durChapterPos")) ?? value["durChapterPos"] as? Int ?? 0),
            time:Int64(value.str("durChapterTime")) ?? value["durChapterTime"] as? Int64 ?? 0,
            count:max(0, Int(value.str("totalChapterNum")) ?? value["totalChapterNum"] as? Int ?? 0),
            last:value.str("latestChapterTitle").or(value.str("durChapterTitle"))
        )
        if book.url.isEmpty { book.url=value.str("originName") }
        return book
    }
}

struct ImportBatch:Identifiable {
    let id=UUID()
    var entries=[Config]()
    var snapshot:Snapshot?
    var directory:URL?
    var progress=[ProgressRecord]()
    var legacyBooks=[Book]()
    var secrets=[String:String]()
    var warnings=[String]()
    static func read(_ bytes:Data,kind:Kind?=nil)throws ->ImportBatch {
        let value=try JSONSerialization.jsonObject(with:bytes)
        guard let list=(value as? [Object]) ?? (value as? Object).map({[$0]}) else {throw Problem("需要 JSON 对象或数组")}
        var batch=ImportBatch()
        for fields in list {
            let type:Kind
            if let kind {type=kind}
            else if fields["bookSourceUrl"] != nil {type = .source}
            else if fields["sourceUrl"] != nil {type = .rss}
            else if fields["pattern"] != nil {type = .replace}
            else if fields["url"] != nil {type = .tts}
            else {throw Problem("未识别的配置格式")}
            var c=Config(type,fields)
            try c.validate()
            if type == .tts {
                var t=VoiceConfig(c)
                let key=t.extractSecret()
                if !key.isEmpty {batch.secrets[t.account]=key}
                c=try t.config()
            }
            batch.entries.append(c)
        }
        return batch
    }
    static func archive(_ file:URL)throws ->ImportBatch {
        let dir=URL.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try LocalBooks.unpack(file,into:dir)
        var batch=ImportBatch(directory:dir)
        for url in try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil) where url.pathExtension.lowercased()=="json" {
            let bytes=try Data(contentsOf:url)
            let filename=url.lastPathComponent
            if filename=="legado-ios.json" {
                batch.snapshot=try JSONDecoder().decode(Snapshot.self,from:bytes)
            } else if filename=="bookshelf.json" {
                if let values=try? JSONSerialization.jsonObject(with:bytes) as? [Object] {
                    batch.legacyBooks=values.compactMap(Book.fromAndroid)
                }
            } else if let kind=Kind.allCases.first(where:{$0.file.lowercased()==filename.lowercased() || $0.rawValue.lowercased()==url.deletingPathExtension().lastPathComponent.lowercased()}) {
                let parsed=try read(bytes,kind:kind)
                batch.entries+=parsed.entries
                batch.secrets.merge(parsed.secrets){_,new in new}
            }
        }
        guard !batch.entries.isEmpty || batch.snapshot != nil || !batch.progress.isEmpty || !batch.legacyBooks.isEmpty else {throw Problem("ZIP 中没有可导入的阅读配置。")}
        return batch
    }
}
struct Snapshot:Codable {
    var shelf:[ShelfItem]
    var prefs:Preferences
    var marks:[Mark]
    var articles:[Article]
    var bodies:[String:[String:String]]
}

enum Portable {
    static func clean(_ fields:Object) -> Object {
        var result=fields
        let privateFields=["cookie","authorization","proxy-authorization","x-api-key","apikey","api_key","access_token","password","logininfo","loginheader","token"]
        for (key,value) in fields {
            let lower=key.lowercased()
            if privateFields.contains(lower) && !string(value).contains("{{apiKey}}") { result.removeValue(forKey:key) }
            else if let obj=value as? Object {result[key]=clean(obj)}
            else if ["header","headers","variables","query","body"].contains(lower),let obj=try? parse(string(value)) as? Object {result[key]=try? json(clean(obj))}
            else if let text=value as? String {
                let (url,options)=text.requestParts
                let safe=url.replace(#"(?i)([?&](?:api[_-]?key|access_token|token|password)=)(?!\{\{)[^&\s]+"#,with:"$1")
                if !options.isEmpty,let opts=try? parse(options) as? Object {
                    result[key]=safe+","+((try? json(clean(opts))) ?? "{}")
                } else {result[key]=options.isEmpty ? safe:text}
            }
        }
        return result
    }
    static func export(_ configs:[Config])throws ->Data {
        try JSONSerialization.data(withJSONObject:configs.map{clean($0.data)},options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
    }
}
@MainActor extension Library {
    func importFile(_ url:URL,kind:Kind?=nil) async throws {
        let access=url.startAccessingSecurityScopedResource()
        defer {if access {url.stopAccessingSecurityScopedResource()}}
        let root=Self.root
        switch url.pathExtension.lowercased() {
        case "txt","epub":
            let (item,bodies)=try await Task.detached {
                try url.pathExtension.lowercased()=="txt" ? LocalBooks.txt(Data(contentsOf:url),name:url.deletingPathExtension().lastPathComponent):LocalBooks.epub(url,root:root)
            }.value
            try save(item,bodies:bodies)
            tab=0;reading=item.book
        case "zip":pending=try await Task.detached {try ImportBatch.archive(url)}.value
        default:pending=try ImportBatch.read(Data(contentsOf:url),kind:kind)
        }
    }
    func importText(_ raw:String,kind:Kind?=nil) async throws {
        let text=raw.trimmed
        if let url=URL(string:text),["http","https"].contains(url.scheme ?? "") {
            let (bytes,_)=try await NetworkClient().send(URLRequest(url:url))
            if bytes.starts(with:[0x50,0x4b]) {
                let file=URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".zip")
                try bytes.write(to:file);defer {try? FileManager.default.removeItem(at:file)}
                pending=try ImportBatch.archive(file)
            } else {pending=try ImportBatch.read(bytes,kind:kind)}
        } else {pending=try ImportBatch.read(Data(text.utf8),kind:kind)}
    }
    func apply(_ batch:ImportBatch)throws {
        var merged=configs
        for var entry in batch.entries {
            if let i=merged.firstIndex(where:{$0.id==entry.id}) {
                let old=merged[i]
                var fields=entry.data
                for key in [entry.kind.enabledKey,"customOrder","order","customCoverUrl"] where old.data[key] != nil {fields[key]=old.data[key]}
                entry.data=fields;merged[i]=entry
            } else {merged.append(entry)}
        }
        for imported in batch.legacyBooks {
            let source = imported.source
            if let oldIndex=books.firstIndex(where: { $0.name == imported.name && $0.author == imported.author && $0.source == source }) {
                var updated=imported
                updated.id=books[oldIndex].id
                updated.group=books[oldIndex].group.isEmpty ? imported.group : books[oldIndex].group
                try save(ShelfItem(book:updated,chapters:try chapters(books[oldIndex])))
            } else {
                try save(ShelfItem(book:imported,chapters:[]))
            }
        }
        if let snap=batch.snapshot,let dir=batch.directory {
            for var item in snap.shelf {
                guard UUID(uuidString:item.book.id) != nil else {throw Problem("无效的书籍标识")}
                if let old=book(item.book.id) {
                    item.book.cover=old.cover.or(item.book.cover)
                    if old.time>item.book.time {item.book.index=old.index;item.book.offset=old.offset;item.book.time=old.time}
                }
                let src=dir.appendingPathComponent(item.book.id)
                let dest=Self.root.appendingPathComponent(item.book.id)
                if FileManager.default.fileExists(atPath:src.path) && !FileManager.default.fileExists(atPath:dest.path) {try FileManager.default.copyItem(at:src,to:dest)}
                try save(item,bodies:snap.bodies[item.book.id] ?? [:])
            }
            for m in snap.marks where !marks.contains(where:{$0.id==m.id}) {marks.append(m)}
            for a in snap.articles where !articles.contains(where:{$0.id==a.id}) {articles.append(a)}
            var settings=snap.prefs
            settings.davURL=prefs.davURL;settings.autoSync=prefs.autoSync;settings.engine=""
            prefs=settings;savePrefs();persist(marks,"marks");persist(articles,"articles")
        }
        for record in batch.progress {
            if var b=books.first(where:{$0.name==record.name && $0.author==record.author}) {record.apply(to:&b);progress(b)}
        }
        for (account,value) in batch.secrets {try Vault.set(value,for:account)}
        try store.put(merged,"configs");configs=merged
    }
    func backup() throws ->URL {
        let fm=FileManager.default
        let dir=URL.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}
        for kind in Kind.allCases {try Portable.export(sources(kind)).write(to:dir.appendingPathComponent(kind.file))}
        var settings=prefs
        settings.davURL="";settings.autoSync=false
        var snap=Snapshot(shelf:[],prefs:settings,marks:marks,articles:articles,bodies:[:])
        for book in books {
            let list=try chapters(book)
            snap.shelf.append(ShelfItem(book:book,chapters:list))
            guard book.local else {continue}
            for ch in list {snap.bodies[book.id,default:[:]][ch.url]=try store.cached(book,ch.url)}
            let folder=Self.root.appendingPathComponent(book.id)
            if fm.fileExists(atPath:folder.path) {try fm.copyItem(at:folder,to:dir.appendingPathComponent(book.id))}
        }
        try JSONEncoder().encode(snap).write(to:dir.appendingPathComponent("legado-ios.json"))
        let file=URL.temporaryDirectory.appendingPathComponent("backup-\(now()).zip")
        try fm.zipItem(at:dir,to:file,shouldKeepParent:false,compressionMethod:.deflate)
        return file
    }
    func sync(_ book:Book) async throws {
        let dav=try DAV(prefs.davURL)
        let list=try chapters(book)
        let local=ProgressRecord(book,title:list.indices.contains(book.index) ? list[book.index].title:nil)
        if let remote=try await dav.sync(local),var current=self.book(book.id) {
            remote.apply(to:&current);progress(current)
        }
    }
}

struct DAV {
    let url:URL
    let auth:String
    var client:NetworkClient
    init(_ base:String,client:NetworkClient=NetworkClient())throws {
        guard let target=URL(string:base.hasSuffix("/") ? base:base+"/"),target.host != nil, target.user==nil,target.password==nil,["http","https"].contains(target.scheme ?? "") else {throw Problem("请先设置 WebDAV 目录地址")}
        url=target;self.client=client
        auth=Vault.read("dav:"+base)
    }
    func request(_ method:String,_ path:String="",bytes:Data?=nil,allow:Set<Int>=[])async throws ->(Data,HTTPURLResponse) {
        guard !path.hasPrefix("/"),!path.contains(".."),let target=URL(string:path,relativeTo:url)?.absoluteURL,target.host==url.host,target.scheme==url.scheme,target.port==url.port else {throw Problem("WebDAV 路径无效")}
        var r=URLRequest(url:target);r.httpMethod=method;r.httpBody=bytes
        if !auth.isEmpty {r.setValue("Basic "+Data(auth.utf8).base64EncodedString(),forHTTPHeaderField:"Authorization")}
        if method=="PROPFIND" {r.setValue("1",forHTTPHeaderField:"Depth")}
        if method=="PUT" {r.setValue(path.hasSuffix(".zip") ? "application/zip":"application/json",forHTTPHeaderField:"Content-Type")}
        return try await client.send(r,accept:allow)
    }
    func sync(_ local:ProgressRecord)async throws ->ProgressRecord? {
        _=try await request("MKCOL","bookProgress/",allow:[405])
        let (data,res)=try await request("GET",local.path,allow:[404])
        if res.statusCode != 404 {
            let remote=try JSONDecoder().decode(ProgressRecord.self,from:data)
            guard remote.name==local.name,remote.author==local.author else {throw Problem("远端阅读进度与书籍不符")}
            if remote.durChapterTime>=local.durChapterTime {return remote}
        }
        _=try await request("PUT",local.path,bytes:JSONEncoder().encode(local))
        return nil
    }
    func list()async throws->[String] {
        let (data,_)=try await request("PROPFIND")
        let xml=String(decoding:data,as:UTF8.self)
        let re=try NSRegularExpression(pattern:#"(?i)<(?:[\w.-]+:)?href[^>]*>([^<]+\.zip)</"#)
        return re.matches(in:xml,range:NSRange(xml.startIndex...,in:xml)).map{ (xml as NSString).substring(with:$0.range(at:1)).components(separatedBy:"/").last ?? "" }.sorted(by:>)
    }
}

