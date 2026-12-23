import Foundation
import Security

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
typealias Object = [String: Any]
func json(_ value: Any, pretty: Bool = false) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: pretty ? [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes,.fragmentsAllowed] : [.withoutEscapingSlashes,.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
}
func parse(_ text: String) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
}
func string(_ value: Any?) -> String {
    if let s = value as? String { return s }
    if value == nil || value is NSNull { return "" }
    return (try? json(value!)) ?? ""
}
func object(_ value: Any?) -> Object {
    if let o = value as? Object { return o }
    return (try? parse(value as? String ?? "") as? Object) ?? [:]
}
extension Dictionary where Key == String, Value == Any {
    func str(_ key: String, _ fallback: String = "") -> String { string(self[key]).or(fallback) }
    func obj(_ key: String) -> Object { object(self[key]) }
    func flag(_ key:String, _ fallback:Bool = true) -> Bool { self[key] as? Bool ?? fallback }
}
extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func or(_ fallback: String) -> String { isEmpty ? fallback : self }
    func absolute(_ base: String) -> String {
        guard !isEmpty else { return "" }
        let parts = requestParts
        let link = URL(string:parts.0,relativeTo:URL(string:base))?.absoluteString ?? parts.0
        return parts.1.isEmpty ? link : link + "," + parts.1
    }
    var requestParts: (String,String) {
        guard let r = range(of:#",\s*(?=\{(?!\{))"#,options:.regularExpression) else { return (trimmed,"") }
        return (String(self[..<r.lowerBound]).trimmed,String(self[r.upperBound...]))
    }
    var encoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(.init(charactersIn:"-._~"))) ?? ""
    }
    func replace(_ pattern:String, with text:String) -> String {
        replacingOccurrences(of:pattern,with:text,options:.regularExpression)
    }
}
func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

enum Kind: String, Codable, CaseIterable, Identifiable {
    case source = "bookSource", rss = "rssSource", replace = "replaceRule", tts = "httpTTS"
    var id:String { rawValue }
    var file:String { (self == .rss ? "rssSources" : rawValue) + ".json" }
    var title:String {
        switch self { case .source: return "书源"; case .rss:return "订阅源"; case .replace: return "替换规则"; case .tts:return "朗读引擎" }
    }
    var icon:String {
        switch self { case .source:return "books.vertical";case .rss:return "dot.radiowaves.left.and.right";case .replace:return "text.badge.checkmark";case .tts:return "waveform" }
    }
    var nameKey:String { self == .source ? "bookSourceName" : self == .rss ? "sourceName" : "name" }
    var key:String { self == .source ? "bookSourceUrl" : self == .rss ? "sourceUrl" : "id" }
    var enabledKey:String { self == .replace ? "isEnabled" : "enabled" }
}

struct Config: Codable, Identifiable {
    var kind:Kind
    private var raw:String
    init(_ kind:Kind,_ values:Object = [:]) {
        self.kind = kind
        var fields = values
        if kind.key == "id" && fields.str("id").isEmpty { fields["id"] = Int64.random(in:1...9_007_199_254_740_990) }
        raw = (try? json(fields)) ?? "{}"
    }
    var data:Object {
        get { object(raw) }
        set { raw = (try? json(newValue)) ?? raw }
    }
    var id:String { kind.rawValue + ":" + data.str(kind.key) }
    var name:String { data.str(kind.nameKey).or(data.str(kind.key)) }
    var enabled:Bool { data.flag(kind.enabledKey) }
    func validate() throws {
        if data.str(kind.key).trimmed.isEmpty || (kind == .tts && data.str("url").isEmpty) || (kind == .replace && data.str("pattern").isEmpty) {
            throw Problem("\(kind.title)缺少必要字段，请检查地址或规则。")
        }
    }
}

struct Chapter: Codable, Hashable, Identifiable {
    var title:String
    var url:String
    var id:String { url }
}
struct Book: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name:String
    var author = ""
    var cover = ""
    var summary = ""
    var source = ""
    var url = ""
    var toc = ""
    var group = ""
    var index = 0
    var offset = 0
    var time:Int64 = 0
    var count = 0
    var last = ""
    var added = now()
    var local: Bool { source.isEmpty }
    var unread:Int { max(0,count-index-(time == 0 ? 0 : 1)) }
    var info:Object { ["name":name,"author":author,"bookUrl":url,"tocUrl":toc,"origin":source,"coverUrl":cover] }
    mutating func update(_ chapters:[Chapter]) {
        count = chapters.count
        index = min(index,max(0,count-1))
        last = chapters.last?.title ?? ""
    }
}
struct ShelfItem:Codable {
    var book:Book
    var chapters:[Chapter]
}
struct Mark:Codable, Identifiable {
    var id = UUID().uuidString
    var bookID:String
    var chapter:Int
    var offset:Int
    var label:String
    var note = ""
}
struct Article:Codable, Identifiable, Hashable {
    var source:String
    var title:String
    var url:String
    var intro:String
    var date:String
    var read = false
    var star = false
    var id:String { source + "|" + url }
}
struct Preferences:Codable, Equatable {
    var size = 21.0, spacing = 8.0, paragraph = 12.0
    var bold = false, hideStatus = false, grid = true
    var font = "", theme = 0, background = "", conversion = 0, turning = 0, direction = 0
    var engine = "", speed = 1.0, minutes = 0
    var davURL = "", autoSync = false, sort = 0, appearance = 0
}
struct ProgressRecord: Codable, Equatable {
    var name:String
    var author:String
    var durChapterIndex:Int
    var durChapterPos:Int
    var durChapterTime:Int64
    var durChapterTitle:String?
    init(_ b:Book, title:String?) {
        name=b.name;author=b.author;durChapterIndex=b.index;durChapterPos=b.offset;durChapterTime=b.time;durChapterTitle=title
    }
    var path:String { "bookProgress/" + "\(name)_\(author)".encoded + ".json" }
    func apply(to b:inout Book) {
        guard name == b.name,author == b.author,durChapterTime > b.time,durChapterIndex >= 0,durChapterIndex < b.count else { return }
        b.index=durChapterIndex; b.offset=max(0,durChapterPos); b.time=durChapterTime
    }
}

// Secrets are scoped to a specific endpoint. Imported configurations cannot inherit credentials by matching an ID alone.
enum Vault {
    private static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"io.elliottao.legado.app.ios",kSecAttrAccount as String:account]
    }
    static func read(_ key:String) -> String {
        var q=query(key);q[kSecReturnData as String]=true
        var value:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&value)==errSecSuccess, let data=value as? Data else { return "" }
        return String(decoding:data,as:UTF8.self)
    }
    static func set(_ value:String, for key:String) throws {
        let q=query(key)
        if value.isEmpty { SecItemDelete(q as CFDictionary);return }
        let changes=[kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as [String:Any]
        var result=SecItemUpdate(q as CFDictionary,changes as CFDictionary)
        if result==errSecItemNotFound { result=SecItemAdd(q.merging(changes){_,v in v} as CFDictionary,nil) }
        guard result==errSecSuccess else { throw Problem("无法保存到钥匙串（\(result)）") }
    }
}

