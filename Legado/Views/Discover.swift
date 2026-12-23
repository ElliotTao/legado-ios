import SwiftUI
import WebKit

struct Discovery:View {
    @EnvironmentObject var lib:Library
    @State private var query=""
    @State private var selected=""
    @State private var explore:String?
    @State private var results=[Book]()
    @State private var status=""
    @State private var loading=false
    @State private var page=1
    @State private var job:Task<Void,Never>?
    var replacing:Book?
    var sources:[Config] {lib.sources(.source).filter(\.enabled)}
    var body:some View {
        List {
            if sources.isEmpty {
                ContentUnavailableView("尚未添加书源",systemImage:"books.vertical",description:Text("导入安卓阅读书源后，就能搜索书籍和浏览分类。"))
                NavigationLink("添加或导入书源"){ConfigList(kind:.source)}
            } else {
                Picker("搜索范围",selection:$selected) {
                    Text("全部书源").tag("")
                    ForEach(sources){c in Text(c.name).tag(c.id)}
                }
                if loading {ProgressView("正在查找…")}
                if !status.isEmpty {Text(status).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)}
                if !results.isEmpty {
                    Section("共 \(results.count) 个结果") {
                        ForEach(results){book in
                            NavigationLink {Details(book:book,replacing:replacing)} label:{
                                VStack(alignment:.leading){BookRow(book:book);Text(lib.config(book.source)?.name ?? "").font(.caption).foregroundStyle(Color.jade)}
                            }
                        }
                        Button("加载下一页"){page+=1;run(more:true)}.disabled(loading)
                    }
                } else if !loading {
                    Section("按书源发现"){
                        ForEach(sources){source in
                            let categories=try? BookRuleEngine(source:source).categories()
                            if let categories,!categories.isEmpty,source.data.flag("enabledExplore") {
                                DisclosureGroup(source.name){
                                    ForEach(Array(categories.enumerated()),id:\.offset){_,category in Button(category.0){selected=source.id;explore=category.1;run()}}
                                }
                            } else {Button(source.name){selected=source.id;explore=nil;if !query.isEmpty {run()}}}
                        }
                    }
                }
            }
        }
        .navigationTitle(replacing==nil ? "发现":"换源")
        .searchable(text:$query,prompt:"输入书名或作者，回车搜索")
        .onSubmit(of:.search){explore=nil;run()}
        .onAppear{if let replacing,query.isEmpty {query=replacing.name;run()}}
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing){
                if !results.isEmpty || loading {Button("重置"){job?.cancel();results=[];status="";loading=false;explore=nil;selected=""}}
                NavigationLink {ConfigList(kind:.source)} label:{Image(systemName:"slider.horizontal.3")}
            }
        }
    }
    func run(more:Bool=false) {
        job?.cancel()
        if !more {page=1;results=[]}
        let group=sources.filter{selected.isEmpty || selected==$0.id}
        let engines=group.map{lib.engine($0)}
        let key=query,number=page,link=explore
        loading=true;status=""
        job=Task {
            await withTaskGroup(of:([Book],String).self){g in
                for engine in engines {
                    g.addTask {
                        do {return (try await engine.search(key,page:number,explore:link),"")}
                        catch {return ([],engine.source.name+" · "+error.localizedDescription)}
                    }
                }
                for await (books,error) in g {
                    if Task.isCancelled {return}
                    if !error.isEmpty {lib.record(error);status=error}
                    for b in books where !results.contains(where:{$0.source==b.source && $0.url==b.url}) {results.append(b)}
                }
            }
            if !Task.isCancelled {loading=false;if results.isEmpty && status.isEmpty {status="未找到匹配书籍"}}
        }
    }
}
struct Details:View {
    @EnvironmentObject var lib:Library
    let book:Book
    var replacing:Book?
    @State private var item:ShelfItem?
    @State private var error=""
    @State private var reverse=false
    var existing:Book? {replacing ?? lib.books.first{$0.id==book.id || (!$0.local && $0.source==book.source && $0.url==book.url)}}
    var body:some View {
        List {
            let b=item?.book ?? book
            Section {
                BookRow(book:b)
                if !b.summary.isEmpty {Text(b.summary).font(.subheadline).foregroundStyle(.secondary)}
                if let source=lib.config(b.source){Text(source.name).font(.caption).foregroundStyle(Color.jade)}
                if let item {
                    HStack {
                        if existing==nil {Button("加入书架"){open(item,read:false)}.buttonStyle(.bordered)}
                        Button(replacing==nil ? "开始阅读":"换源并阅读"){open(item)}.buttonStyle(.borderedProminent)
                    }
                } else if error.isEmpty {ProgressView("获取目录…")}
                else {Text(error).foregroundStyle(.red);Button("重试"){Task{await load()}}}
            }
            if let item {
                Section {
                    let list=Array(item.chapters.indices)
                    ForEach(reverse ? list.reversed().map{$0}:list,id:\.self){i in
                        Button(item.chapters[i].title){open(item,chapter:i)}.foregroundStyle(i==existing?.index ? Color.jade:Color.primary)
                    }
                } header:{HStack{Text("目录 · \(item.chapters.count) 章");Spacer();Button(reverse ? "正序":"倒序"){reverse.toggle()}}}
            }
        }.navigationTitle("书籍详情").navigationBarTitleDisplayMode(.inline).task {await load()}
    }
    func load()async {
        error=""
        do {
            if let b=existing,replacing==nil {item=try ShelfItem(book:b,chapters:lib.chapters(b))}
            else if let c=lib.config(book.source) {item=try await lib.engine(c).details(book)}
            else {throw Problem("无法找到书源")}
        }catch {self.error=error.localizedDescription}
    }
    func open(_ item:ShelfItem,chapter:Int?=nil,read:Bool=true){
        var target=item
        if let old=existing {
            target.book.id=old.id;target.book.group=old.group
            target.book.index=min(old.index,max(0,item.chapters.count-1))
            target.book.offset=old.offset;target.book.time=old.time
        }
        if let chapter {target.book.index=chapter;target.book.offset=0;target.book.time=now()}
        do {try lib.save(target);if read {lib.reading=target.book}}
        catch {lib.message=error.localizedDescription}
    }
}

struct Browser:UIViewRepresentable {
    let url:String
    var js=true
    class Coordinator:NSObject,WKNavigationDelegate {
        var last=""
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies {cookies in
                cookies.forEach{HTTPCookieStorage.shared.setCookie($0)}
            }
        }
    }
    func makeCoordinator()->Coordinator {Coordinator()}
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript=js
        let view=WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate=context.coordinator
        view.allowsBackForwardNavigationGestures=true
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context) {
        if context.coordinator.last != url,let link=URL(string:url),["http","https"].contains(link.scheme ?? "") {
            context.coordinator.last=url;view.load(URLRequest(url:link))
        }
    }
}

struct Feeds:View {
    @EnvironmentObject var lib:Library
    @State private var filter=""
    @State private var stars=false
    @State private var refreshing=false
    var rows:[Article] {lib.articles.filter{(!stars || $0.star) && (filter.isEmpty || $0.source==filter)}}
    var body:some View {
        List {
            Picker("订阅源",selection:$filter) {
                Text("全部").tag("")
                ForEach(lib.sources(.rss)){c in Text(c.name).tag(c.id)}
            }
            if refreshing {ProgressView("刷新订阅…")}
            if rows.isEmpty {
                ContentUnavailableView(stars ? "暂无收藏":"暂无文章",systemImage:"newspaper",description:Text("添加 RSS 或安卓订阅源后下拉刷新。"))
                NavigationLink("管理订阅源"){ConfigList(kind:.rss)}
            }
            ForEach(rows) {a in
                NavigationLink {ArticleView(article:a)} label:{
                    VStack(alignment:.leading,spacing:7) {
                        Text(a.title).font(.headline).foregroundStyle(a.read ? .secondary:.primary)
                        Text(a.intro.replace("<[^>]*>",with:"")).lineLimit(2).font(.subheadline)
                        Text((lib.config(a.source)?.name ?? "")+"  "+a.date).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,6)
                }.swipeActions{Button(a.star ? "取消收藏":"收藏"){update(a,star:true)}.tint(.orange)}
            }
        }.navigationTitle("订阅").refreshable{await refresh()}
        .toolbar {
            ToolbarItemGroup(placement:.topBarTrailing){
                Button{stars.toggle()}label:{Image(systemName:stars ? "star.fill":"star")}
                Button{Task{await refresh()}}label:{Image(systemName:"arrow.clockwise")}.disabled(refreshing)
                NavigationLink{ConfigList(kind:.rss)}label:{Image(systemName:"plus")}
            }
        }
    }
    func update(_ a:Article,star:Bool) {
        if let i=lib.articles.firstIndex(where:{$0.id==a.id}) {
            if star {lib.articles[i].star.toggle()} else {lib.articles[i].read=true}
            lib.persist(lib.articles,"articles")
        }
    }
    func refresh()async {
        refreshing=true;defer {refreshing=false}
        var failures=[String]()
        for c in lib.sources(.rss) where c.enabled && (filter.isEmpty || c.id==filter) {
            do {
                let rows=try await lib.engine(c).feed()
                for var a in rows.reversed() {
                    if let index=lib.articles.firstIndex(where:{$0.id==a.id}) {
                        let old=lib.articles.remove(at:index);a.star=old.star;a.read=old.read
                    }
                    lib.articles.insert(a,at:0)
                }
            }catch {failures.append(c.name+" · "+error.localizedDescription)}
        }
        lib.persist(lib.articles,"articles")
        if !failures.isEmpty {lib.message=failures.joined(separator:"\n")}
    }
}
struct ArticleView:View {
    @EnvironmentObject var lib:Library
    let article:Article
    @State private var content=""
    var body:some View {
        Group {
            if content.isEmpty {Browser(url:article.url,js:lib.config(article.source)?.data.flag("enableJs") ?? true)}
            else {ScrollView{Text(content).lineSpacing(7).padding().textSelection(.enabled)}}
        }.navigationTitle(article.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let i=lib.articles.firstIndex(where:{$0.id==article.id}) {
                Button{lib.articles[i].star.toggle();lib.persist(lib.articles,"articles")}label:{Image(systemName:lib.articles[i].star ? "star.fill":"star")}
            }
        }
        .task {
            if let i=lib.articles.firstIndex(where:{$0.id==article.id}) {lib.articles[i].read=true;lib.persist(lib.articles,"articles")}
            if let c=lib.config(article.source),!c.data.str("ruleContent").isEmpty {
                let engine=lib.engine(c)
                do {
                    let (html,url)=try await engine.fetch(article.url,engine.context(article.url))
                    let result=try Rule(script:engine.context(url)).value(c.data.str("ruleContent"),html)
                    content=try LocalBooks.cleanHTML(result,base:url)
                }catch {lib.record(error.localizedDescription)}
            }
        }
    }
}

