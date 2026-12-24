import SwiftUI
import GRDB

final class Store {
    let db:DatabaseQueue
    init(path:String? = nil) throws {
        if let path { db = try DatabaseQueue(path:path) } else { db = try DatabaseQueue() }
        var migrations = DatabaseMigrator()
        migrations.registerMigration("library-1") { db in
            for table in ["books","chapters","settings","configs","marks","articles"] {
                try db.execute(sql:"CREATE TABLE \(table) (id TEXT PRIMARY KEY, value BLOB NOT NULL)")
            }
            try db.execute(sql:"CREATE TABLE content (book TEXT, url TEXT, body TEXT NOT NULL, local INTEGER NOT NULL, PRIMARY KEY(book,url))")
        }
        try migrations.migrate(db)
    }
    func get<T:Decodable>(_ table:String, _ id:String="all", default fallback:T) throws -> T {
        try db.read { db in
            guard let data=try Data.fetchOne(db,sql:"SELECT value FROM \(table) WHERE id=?",arguments:[id]) else {return fallback}
            return try JSONDecoder().decode(T.self,from:data)
        }
    }
    func put<T:Encodable>(_ value:T,_ table:String,_ id:String="all") throws {
        let data=try JSONEncoder().encode(value)
        try db.write { db in try db.execute(sql:"INSERT OR REPLACE INTO \(table) VALUES (?,?)",arguments:[id,data]) }
    }
    func putAsync<T:Encodable>(_ value:T,_ table:String,_ id:String="all") throws {
        let data=try JSONEncoder().encode(value)
        db.asyncWriteWithoutTransaction { db in
            try? db.execute(sql:"INSERT OR REPLACE INTO \(table) VALUES (?,?)",arguments:[id,data])
        }
    }
    func save(_ item:ShelfItem, bodies:[String:String], books:[Book]) throws {
        let list=try JSONEncoder().encode(books)
        let chapters=try JSONEncoder().encode(item.chapters)
        try db.write { db in
            try db.execute(sql:"INSERT OR REPLACE INTO books VALUES ('all',?)",arguments:[list])
            try db.execute(sql:"INSERT OR REPLACE INTO chapters VALUES (?,?)",arguments:[item.book.id,chapters])
            for (url,text) in bodies {
                try db.execute(sql:"INSERT OR REPLACE INTO content VALUES (?,?,?,?)",arguments:[item.book.id,url,text,item.book.local])
            }
        }
    }
    func cached(_ book:Book,_ url:String)throws ->String? {
        try db.read { try String.fetchOne($0,sql:"SELECT body FROM content WHERE book=? AND url=?",arguments:[book.id,url]) }
    }
    func cache(_ book:Book,_ url:String,_ text:String)throws {
        try db.write { try $0.execute(sql:"INSERT OR REPLACE INTO content VALUES (?,?,?,0)",arguments:[book.id,url,text]) }
    }
    func clearCache() throws { try db.write { try $0.execute(sql:"DELETE FROM content WHERE local=0") } }
    func delete(_ id:String) throws {
        try db.write { db in
            try db.execute(sql:"DELETE FROM content WHERE book=?",arguments:[id])
            try db.execute(sql:"DELETE FROM chapters WHERE id=?",arguments:[id])
        }
    }
}

@MainActor final class Library:ObservableObject {
    private var prefsSaveTask:Task<Void,Never>?
    let store:Store
    @Published var books:[Book]=[]
    @Published var configs:[Config]=[]
    @Published var marks:[Mark]=[]
    @Published var prefs=Preferences()
    @Published var message:String?
    @Published var pending:ImportBatch?
    @Published var reading:Book?
    @Published var tab=0
    @Published var busy:String?
    @Published var logs:[String]=[]
    static let root=URL.applicationSupportDirectory.appendingPathComponent("Legado",isDirectory:true)
    static func folder(_ name:String)throws -> URL {
        let url=root.appendingPathComponent(name,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    private struct StoredConfig: Decodable {
        let value: Config?
        init(from decoder: Decoder) { value = try? Config(from: decoder) }
    }
    init(store:Store) throws {
        self.store=store
        books=try store.get("books",default:[])
        let storedConfigs:[StoredConfig]=try store.get("configs",default:[])
        configs=storedConfigs.compactMap(\.value)
        prefs=try store.get("settings",default:Preferences())
        marks=try store.get("marks",default:[])
    }
    static func open()throws ->Library {
        if let fonts=try? FileManager.default.contentsOfDirectory(at:folder("Fonts"),includingPropertiesForKeys:nil){for font in fonts {_ = Style.register(font)}};let path=try folder("").appendingPathComponent("library.sqlite").path
        return try Library(store:Store(path:path))
    }
    func persist<T:Encodable>(_ value:T,_ name:String) {
        do {try store.put(value,name)} catch {message=error.localizedDescription}
    }
    func savePrefs(immediate:Bool=false) {
        prefsSaveTask?.cancel()
        let value=prefs
        prefsSaveTask=Task {
            if !immediate {do {try await Task.sleep(for:.milliseconds(180))} catch {return}}
            guard !Task.isCancelled else{return}
            do {try store.putAsync(value,"settings")} catch {message=error.localizedDescription}
        }
    }
    func sources(_ kind:Kind)->[Config] { configs.filter{$0.kind==kind} }
    func config(_ id:String)->Config? { configs.first{$0.id==id} }
    func upsert(_ entry:Config, replacing old:String?=nil) throws {
        try entry.validate()
        var copy=configs
        if let old,old != entry.id {copy.removeAll{$0.id==old}}
        if let n=copy.firstIndex(where:{$0.id==entry.id}) {copy[n]=entry} else {copy.append(entry)}
        try store.put(copy,"configs");configs=copy
    }
    func chapters(_ book:Book) throws -> [Chapter] {try store.get("chapters",book.id,default:[]) }
    func book(_ id:String)->Book? {books.first{$0.id==id}}
    func save(_ item:ShelfItem, bodies:[String:String]=[:]) throws {
        var list=books
        if let n=list.firstIndex(where:{$0.id==item.book.id}) {list[n]=item.book} else {list.insert(item.book,at:0)}
        try store.save(item,bodies:bodies,books:list);books=list
    }
    func remove(_ ids:Set<String>) throws {
        for id in ids {
            try store.delete(id)
            if UUID(uuidString:id) != nil { try? FileManager.default.removeItem(at:Self.root.appendingPathComponent(id)) }
        }
        books.removeAll{ids.contains($0.id)}
        marks.removeAll{ids.contains($0.bookID)}
        try store.put(books,"books");try store.put(marks,"marks")
    }
    func progress(_ b:Book) {
        guard let i=books.firstIndex(where:{$0.id==b.id}) else{return}
        books[i].index=b.index;books[i].offset=b.offset;books[i].time=b.time
        persist(books,"books")
    }
    func record(_ text:String) {
        logs.insert(text,at:0)
        logs=Array(logs.prefix(80))
    }
    func engine(_ c:Config)->BookRuleEngine {
        BookRuleEngine(source:c,client: NetworkClient(log:{[weak self] text in Task { @MainActor in self?.record(text) }}))
    }
    func body(_ book:Book,_ chapter:Chapter)async throws ->String {
        if let value=try store.cached(book,chapter.url) {return value}
        guard let c=config(book.source) else {throw Problem("找不到本书对应的书源或本地正文。")}
        let text=try await engine(c).content(book,chapter)
        try Task.checkCancellation()
        try store.cache(book,chapter.url,text)
        return text
    }
    func refresh(_ book:Book) async throws {
        guard let c=config(book.source) else {throw Problem("书源已移除")}
        let item=try await engine(c).details(book)
        guard var latest=self.book(book.id),latest.source==book.source else{return}
        latest.update(item.chapters)
        try save(ShelfItem(book:latest,chapters:item.chapters))
    }
    func perform(_ label:String?=nil, _ action:@escaping @MainActor ()async throws->Void) {
        Task {
            busy=label
            defer {busy=nil}
            do {try await action()} catch is CancellationError {} catch {message=error.localizedDescription}
        }
    }
}

