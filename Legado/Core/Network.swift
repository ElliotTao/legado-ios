import Foundation
import WebKit
import Fuzi

struct NetworkClient {
    var session: URLSession = .shared
    var log: (String)->Void = {_ in }
    func send(_ request:URLRequest,accept:Set<Int>=[])async throws -> (Data,HTTPURLResponse) {
        guard let url=request.url,["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil else {throw Problem("请输入有效的 HTTP 或 HTTPS 地址")}
        let label="\(request.httpMethod ?? "GET") \(url.host ?? "")"
        do {
            let (data,response)=try await session.data(for:request)
            guard let http=response as? HTTPURLResponse else {throw Problem("无效 HTTP 响应")}
            log("\(label) · HTTP \(http.statusCode) · \(data.count) B")
            guard (200..<300).contains(http.statusCode) || accept.contains(http.statusCode) else {
                let detail=Self.errorDetail(from:data)
                let suffix=detail.isEmpty ? "" : " · \(detail)"
                throw Problem("HTTP \(http.statusCode) · \(url.host ?? "")\(suffix)",statusCode:http.statusCode)
            }
            return (data,http)
        } catch let error as URLError {
            log("\(label) · \(error.errorCode)")
            throw Problem("\(label) · \(error.localizedDescription)",urlErrorCode:error.code)
        }
    }
    static func errorDetail(from data:Data)->String {
        guard !data.isEmpty else {return ""}
        if let obj=try? JSONSerialization.jsonObject(with:data) as? Object {
            for key in ["message","detail","reason","error"] {
                if let text=obj[key] as? String,!text.trimmed.isEmpty {return String(text.trimmed.prefix(160))}
                if let nested=obj[key] as? Object {
                    for sub in ["message","detail","reason","msg"] {
                        if let text=nested[sub] as? String,!text.trimmed.isEmpty {return String(text.trimmed.prefix(160))}
                    }
                }
                if let list=obj[key] as? [Object],let first=list.first {
                    for sub in ["msg","message","detail","reason"] {
                        if let text=first[sub] as? String,!text.trimmed.isEmpty {return String(text.trimmed.prefix(160))}
                    }
                }
            }
        }
        let raw=String(decoding:data,as:UTF8.self).trimmed
        guard !raw.isEmpty,!raw.lowercased().hasPrefix("<!doctype"),!raw.lowercased().hasPrefix("<html") else {return ""}
        return String(raw.prefix(160))
    }
    static func request(_ raw:String,base:String="",script:Script,headers:Object=[:])throws -> URLRequest {
        var raw=raw
        if raw.hasPrefix("@js:") { raw=string(try script.eval(String(raw.dropFirst(4)))) }
        let (path,options)=raw.requestParts
        var value=try script.expand(path,.url)
        if let range=value.range(of:#"<[^<>]*,[^<>]*>"#,options:.regularExpression) {
            let choices=value[range].dropFirst().dropLast().components(separatedBy:",")
            let i=min(max(0,(script.vars["page"] as? Int ?? 1)-1),choices.count-1)
            value.replaceSubrange(range,with:choices[i])
        }
        guard let url=URL(string:value.absolute(base)) else { throw Problem("URL 规则解析失败") }
        var request=URLRequest(url:url,timeoutInterval:25)
        let opt=options.isEmpty ? [:] : try parse(script.expand(options,.json)) as? Object ?? [:]
        request.httpMethod=opt.str("method","GET").uppercased()
        for (key,v) in headers.merging(opt.obj("headers"),uniquingKeysWith:{_,b in b}) {
            request.setValue(try script.expand(string(v)),forHTTPHeaderField:key)
        }
        if request.httpMethod=="POST" {
            let body=opt.str("body")
            if request.value(forHTTPHeaderField:"Content-Type")==nil {
                request.setValue(body.hasPrefix("{") || body.hasPrefix("[") ? "application/json":"application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            }
            request.httpBody=Data(body.utf8)
        }
        return request
    }
}

@MainActor final class WebRenderer:NSObject,WKNavigationDelegate {
    private let view=WKWebView()
    private var pending:CheckedContinuation<String,Error>?
    func render(_ request:URLRequest,js:String) async throws ->String {
        view.navigationDelegate=self
        for cookie in HTTPCookieStorage.shared.cookies(for:request.url!) ?? [] {
            await view.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        }
        let timer=Task { try? await Task.sleep(for:.seconds(25)); if !Task.isCancelled {self.finish(.failure(Problem("动态网页加载超时")))} }
        defer {timer.cancel();view.stopLoading()}
        return try await withCheckedThrowingContinuation { c in
            pending=c; view.load(request)
            self.script=js
        }
    }
    private var script=""
    private func finish(_ result:Result<String,Error>) {pending?.resume(with:result);pending=nil}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        Task {
            do {
                try await Task.sleep(for:.milliseconds(450))
                if !script.isEmpty { _=try await view.evaluateJavaScript(script) }
                let value=try await view.evaluateJavaScript("document.documentElement.outerHTML")
                finish(.success(string(value)))
            } catch { finish(.failure(error)) }
        }
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {finish(.failure(error))}
}

struct BookRuleEngine {
    let source:Config
    var client=NetworkClient()
    var data:Object {source.data}
    var base:String {data.str(source.kind.key)}
    func context(_ url:String,_ key:String="",_ page:Int=1,_ book:Book?=nil,_ chapter:Chapter?=nil)->Script {
        Script(vars:["source":data,"book":book?.info ?? [:],"chapter":["title":chapter?.title ?? "","url":chapter?.url ?? ""],"key":key,"page":page,"url":url,"baseUrl":url],library:data.str("jsLib"))
    }
    func fetch(_ raw:String,_ script:Script)async throws ->(String,String) {
        var headers=data.obj("header")
        if data.str("header").hasPrefix("@js:") { headers=object(try script.eval(String(data.str("header").dropFirst(4)))) }
        var request=try NetworkClient.request(raw,base:base,script:script,headers:headers)
        request.httpShouldHandleCookies=data.flag("enabledCookieJar")
        let options=object(raw.requestParts.1)
        if options.flag("webView",false) || options.str("webView")=="true" {
            let html=try await WebRenderer().render(request,js:options.str("webJs"))
            return (html,request.url!.absoluteString)
        }
        let (bytes,response)=try await client.send(request)
        let text=try LocalBooks.decode(bytes,charset:options.str("charset").or(response.textEncodingName ?? ""))
        return (text,response.url?.absoluteString ?? base)
    }
    func categories() throws ->[(String,String)] {
        var value=data.str("exploreUrl")
        if value.hasPrefix("@js:") {value=string(try context(base).eval(String(value.dropFirst(4))))}
        if let list=try? parse(value) as? [Object] {return list.compactMap{$0.str("url").isEmpty ? nil:($0.str("title"),$0.str("url"))}}
        return value.replacingOccurrences(of:"&&",with:"\n").components(separatedBy:.newlines).compactMap{
            let v=$0.components(separatedBy:"::")
            return v.count>=2 ? (v[0],v.dropFirst().joined(separator:"::")):nil
        }
    }
    func search(_ key:String,page:Int=1,explore:String?=nil)async throws->[Book] {
        let link=explore ?? data.str("searchUrl")
        guard !link.isEmpty else {throw Problem("缺少搜索地址")}
        let (text,url)=try await fetch(link,context(base,key,page))
        let rule=Rule(script:context(url,key,page))
        var fields=data.obj(explore==nil ? "ruleSearch":"ruleExplore")
        if fields.isEmpty {fields=data.obj("ruleSearch")}
        let rows=try rule.list(fields.str("bookList"),text,nodes:true)
        return try rows.compactMap{row in
            func get(_ name:String)throws->String {try rule.value(fields.str(name),row)}
            let name=try get("name")
            guard !name.isEmpty else{return nil}
            return try Book(name:name,author:get("author"),cover:get("coverUrl").absolute(url),summary:get("intro"),source:source.id,url:get("bookUrl").absolute(url).or(url),last:get("lastChapter"))
        }
    }
    func details(_ input:Book)async throws->ShelfItem {
        var book=input
        let (html,url)=try await fetch(book.url,context(base,"",1,book))
        let info=data.obj("ruleBookInfo")
        let rule=Rule(script:context(url,"",1,book))
        let row=info.str("init").isEmpty ? html:try rule.list(info.str("init"),html,nodes:true).first ?? html
        func field(_ key:String)throws->String {try rule.value(info.str(key),row)}
        book.name=try field("name").or(book.name)
        book.author=try field("author").or(book.author)
        book.summary=try field("intro").or(book.summary)
        book.cover=try field("coverUrl").absolute(url).or(book.cover)
        book.toc=try field("tocUrl").absolute(url).or(url)
        let fields=data.obj("ruleToc")
        let list=fields.str("chapterList")
        var chapters=[Chapter](),visited=Set<String>(),seen=Set<String>()
        var next=book.toc
        while !next.isEmpty && visited.insert(next).inserted && visited.count<=100 {
            try Task.checkCancellation()
            let (page,link)=next==url ? (html,url):try await fetch(next,context(url,"",visited.count,book))
            let parser=Rule(script:context(link,"",visited.count,book))
            let rows=try parser.list(list.hasPrefix("-") ? String(list.dropFirst()):list,page,nodes:true)
            for part in rows {
                let name=try parser.value(fields.str("chapterName","text"),part)
                let target=try parser.value(fields.str("chapterUrl","href"),part).absolute(link)
                if !target.isEmpty && seen.insert(target).inserted {chapters.append(Chapter(title:name.or("第 \(chapters.count+1) 章"),url:target))}
            }
            next=try parser.value(fields.str("nextTocUrl"),page).components(separatedBy:"\n")[0].absolute(link)
        }
        if list.hasPrefix("-") {chapters.reverse()}
        guard !chapters.isEmpty else {throw Problem("未解析到目录，请检查 ruleToc.chapterList 和 chapterUrl")}
        book.update(chapters)
        return ShelfItem(book:book,chapters:chapters)
    }
    func content(_ book:Book,_ chapter:Chapter)async throws->String {
        var next=chapter.url,visited=Set<String>(),pages=[String]()
        let fields=data.obj("ruleContent")
        while !next.isEmpty && visited.insert(next).inserted && visited.count<=40 {
            let (html,url)=try await fetch(next,context(book.url,"",visited.count,book,chapter))
            let parser=Rule(script:context(url,"",visited.count,book,chapter))
            var text=try parser.value(fields.str("content"),html)
            if text.contains("<") {text=try LocalBooks.cleanHTML(text,base:url)}
            if !fields.str("replaceRegex").isEmpty {
                let replace=fields.str("replaceRegex")
                text=try parser.value(replace.hasPrefix("##") ? replace:"##"+replace,text)
            }
            pages.append(text)
            next=try parser.value(fields.str("nextContentUrl"),html).components(separatedBy:"\n")[0].absolute(url)
        }
        let body=pages.joined(separator:"\n").trimmed
        guard !body.isEmpty else {throw Problem("正文为空，请检查 ruleContent.content")}
        return body
    }
}

