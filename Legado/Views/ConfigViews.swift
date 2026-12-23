import SwiftUI

struct ConfigList:View {
    @EnvironmentObject var lib:Library
    let kind:Kind
    @State private var editor:Config?
    @State private var export:ExportFile?
    @State private var search=""
    @State private var selecting=false
    @State private var selected=Set<String>()
    @State private var batchDelete=false
    @State private var delete:Config?
    @State private var confirm:Config?
    var rows:[Config] {lib.sources(kind).filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)}}
    var body:some View {
        List {
            voiceSection
            Section {
                if rows.isEmpty {ContentUnavailableView("暂无\(kind.title)",systemImage:kind.icon,description:Text("使用右上角添加，或从文件、剪贴板和网址导入。"))}
                ForEach(rows){entry in configRow(entry)}
            } header:{Text("\(kind.title) · \(rows.count)")}
            if !rows.isEmpty {Button("导出全部",systemImage:"square.and.arrow.up"){share(lib.sources(kind))}}
        }
        .navigationTitle(kind.title+"管理").navigationBarTitleDisplayMode(.inline)
        .searchable(text:$search,prompt:"搜索\(kind.title)")
        .toolbar{toolbarItems}
        .safeAreaInset(edge:.bottom){batchBar}
        .sheet(item:$editor){entry in
            NavigationStack {
                if kind == .tts {VoiceEditor(config:entry)}
                else {RuleEditor(entry:entry)}
            }
        }
        .sheet(item:$export){item in ShareSheet(url:item.url)}
        .confirmationDialog("删除此\(kind.title)？",isPresented:Binding(get:{delete != nil},set:{if !$0 {delete=nil}}),titleVisibility:.visible,presenting:delete){entry in
            Button("删除",role:.destructive){remove([entry])}
        }
        .confirmationDialog("删除选中的 \(selected.count) 个\(kind.title)？",isPresented:$batchDelete,titleVisibility:.visible){
            Button("删除选中项",role:.destructive){remove(rows.filter{selected.contains($0.id)});selected=[];selecting=false}
        } message:{Text("删除后无法撤销。")}
        .alert("启用在线朗读",isPresented:Binding(get:{confirm != nil},set:{if !$0 {confirm=nil}}),presenting:confirm){entry in
            Button("取消",role:.cancel){}
            Button("启用"){let c=VoiceConfig(entry);UserDefaults.standard.set(true,forKey:c.consentKey);lib.prefs.engine=entry.id}
        } message:{entry in Text("将把朗读正文分段发送至 \(URL(string:VoiceConfig(entry).url)?.host ?? entry.name)，可能产生费用。")}
    }
    @ViewBuilder private var voiceSection:some View {
        if kind == .tts {
            Section("当前朗读方式"){
                Button {lib.prefs.engine=""} label:{HStack{Label("系统语音",systemImage:"iphone");Spacer();if lib.prefs.engine.isEmpty {Image(systemName:"checkmark")}}}
                Button("从 Fish Audio 模板新建",systemImage:"plus.rectangle.on.rectangle"){editor=try? VoiceConfig.fish.config()}
            }
        }
    }
    @ToolbarContentBuilder private var toolbarItems:some ToolbarContent {
        ToolbarItemGroup(placement:.topBarTrailing){
            if selecting {Button("全选"){selected=Set(rows.map(\.id))}}
            else {ImportMenu(kind:kind);Button{editor=Config(kind)}label:{Image(systemName:"plus")}}
            Button(selecting ? "完成":"批量") {if selecting {selected=[]};selecting.toggle()}
        }
    }
    @ViewBuilder private var batchBar:some View {
        if selecting {
            HStack(spacing:16) {
                Menu {
                    Button("启用选中项",systemImage:"checkmark.circle"){setEnabled(true)}
                    Button("停用选中项",systemImage:"slash.circle"){setEnabled(false)}
                    Button("导出选中项",systemImage:"square.and.arrow.up"){share(rows.filter{selected.contains($0.id)})}
                } label:{Label("操作",systemImage:"ellipsis.circle").frame(maxWidth:.infinity)}.disabled(selected.isEmpty)
                Button(role:.destructive){batchDelete=true}label:{Label("删除 \(selected.count) 项",systemImage:"trash").frame(maxWidth:.infinity)}.disabled(selected.isEmpty)
            }.buttonStyle(.bordered).padding(.horizontal,18).padding(.vertical,10).background(.bar)
        }
    }
    private func configRow(_ entry:Config)->some View {
        HStack {
            Button {
                if selecting {if selected.contains(entry.id){selected.remove(entry.id)}else{selected.insert(entry.id)}}
                else {editor=entry}
            } label: {
                Group {
                    if selecting {Image(systemName:selected.contains(entry.id) ? "checkmark.circle.fill":"circle").font(.title2).foregroundStyle(selected.contains(entry.id) ? Color.jade:Color.secondary)}
                    else {VStack(alignment:.leading,spacing:6){Text(entry.name).foregroundStyle(.primary).lineLimit(1);Text(description(entry)).font(.caption).foregroundStyle(.secondary).lineLimit(1)}}
                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !selecting && kind == .tts {
                Button(lib.prefs.engine==entry.id ? "使用中":"使用"){confirm=entry}.buttonStyle(.bordered).disabled(lib.prefs.engine==entry.id)
            } else if !selecting {
                Toggle("启用",isOn:Binding(get:{entry.enabled},set:{value in var c=entry;c.data[kind.enabledKey]=value;do {try lib.upsert(c)}catch{lib.message=error.localizedDescription}})).labelsHidden()
            }
        }.swipeActions(edge:.trailing,allowsFullSwipe:false){if !selecting {
            Button("删除",role:.destructive){delete=entry}
            Button("导出"){share([entry])}.tint(.blue)
            Button("复制"){var d=entry.data;d.removeValue(forKey:kind.key);d[kind.nameKey]=entry.name+" 副本";editor=Config(kind,d)}.tint(.orange)
        }}
    }
    func description(_ entry:Config)->String {
        if kind == .tts {let v=VoiceConfig(entry);return v.method+" · "+(URL(string:v.url)?.host ?? v.response)}
        return kind == .replace ? entry.data.str("pattern"):entry.data.str(kind.key)
    }
    func setEnabled(_ enabled:Bool) {
        let targets=Set(selected)
        for index in lib.configs.indices where targets.contains(lib.configs[index].id) {lib.configs[index].data[kind.enabledKey]=enabled}
        if kind == .tts && !enabled && targets.contains(lib.prefs.engine) {lib.prefs.engine=""}
        lib.persist(lib.configs,"configs");selected=[];selecting=false
    }
    func remove(_ entries:[Config]) {
        for entry in entries where kind == .tts {try? Vault.set("",for:VoiceConfig(entry).account)}
        let ids=Set(entries.map(\.id))
        if ids.contains(lib.prefs.engine) {lib.prefs.engine=""}
        lib.configs.removeAll{ids.contains($0.id)};lib.persist(lib.configs,"configs")
    }
    func share(_ entries:[Config]) {
        do {
            let url=URL.temporaryDirectory.appendingPathComponent(kind.file)
            try Portable.export(entries).write(to:url,options:.atomic);export=ExportFile(url:url)
        } catch {lib.message=error.localizedDescription}
    }
}

struct CodeInput:View {
    var label:String
    @Binding var value:String
    var height:CGFloat=85
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextEditor(text:$value).font(.system(.footnote,design:.monospaced)).frame(minHeight:height).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
    }
}
struct RuleEditor:View {
    @EnvironmentObject var lib:Library
    @Environment(\.dismiss) var dismiss
    let entry:Config
    @State private var fields:Object
    @State private var raw=""
    @State private var mode=0
    @State private var error=""
    @State private var debug=""
    @State private var search=""
    @State private var running=false
    init(entry:Config){self.entry=entry;_fields=State(initialValue:entry.data)}
    var kind:Kind {entry.kind}
    let groups:[(String,String,[String])]=[
        ("搜索","ruleSearch",["bookList","name","author","bookUrl","coverUrl","intro","lastChapter"]),
        ("发现","ruleExplore",["bookList","name","author","bookUrl","coverUrl","intro","lastChapter"]),
        ("详情","ruleBookInfo",["init","name","author","intro","coverUrl","tocUrl"]),
        ("目录","ruleToc",["chapterList","chapterName","chapterUrl","nextTocUrl"]),
        ("正文","ruleContent",["content","nextContentUrl","replaceRegex"])
    ]
    func bind(_ key:String,_ parent:String="")->Binding<String>{
        Binding(get:{parent.isEmpty ? fields.str(key):fields.obj(parent).str(key)},set:{v in
            if parent.isEmpty {fields[key]=v}
            else {var d=fields.obj(parent);d[key]=v;fields[parent]=d}
        })
    }
    func flag(_ key:String,_ fallback:Bool=true)->Binding<Bool> {Binding(get:{fields.flag(key,fallback)},set:{fields[key]=$0})}
    func field(_ title:String,_ key:String,_ parent:String="")->some View {
        VStack(alignment:.leading,spacing:5){Text(title).font(.caption).foregroundStyle(.secondary);TextField(key,text:bind(key,parent),axis:.vertical).lineLimit(1...12).autocorrectionDisabled().textInputAutocapitalization(.never)}
    }
    var body:some View {
        Form {
            Picker("编辑方式",selection:Binding(get:{mode},set:{value in
                do {if value==1 {raw=try json(fields,pretty:true)}else {fields=try values()};mode=value;error=""}catch{self.error=error.localizedDescription}
            })){Text("表单").tag(0);Text("JSON").tag(1)}.pickerStyle(.segmented)
            if mode==1 {CodeInput(label:"安卓阅读 JSON",value:$raw,height:390)}
            else {
                Section {
                    field("名称",kind.nameKey)
                    if kind != .replace {field("地址",kind.key)}
                    Toggle("启用",isOn:flag(kind.enabledKey))
                }
                if kind == .source {
                    Section("入口"){field("搜索地址","searchUrl");field("发现分类","exploreUrl");Toggle("启用发现",isOn:flag("enabledExplore"))}
                    ForEach(groups.indices,id:\.self){i in
                        let g=groups[i]
                        DisclosureGroup(g.0){ForEach(g.2,id:\.self){key in field(key,key,g.1)}}
                    }
                } else if kind == .rss {
                    Section("留空时自动解析 RSS / Atom"){
                        Toggle("单一网页",isOn:flag("singleUrl",false));Toggle("网页 JavaScript",isOn:flag("enableJs"))
                        ForEach(["ruleArticles","ruleTitle","ruleLink","ruleDescription","rulePubDate","ruleContent"],id:\.self){key in field(key,key)}
                    }
                } else {
                    Section("净化规则"){
                        field("匹配内容","pattern");field("替换为","replacement");field("生效范围，逗号分隔","scope");field("排除范围","excludeScope")
                        Toggle("正则表达式",isOn:flag("isRegex"));Toggle("标题",isOn:flag("scopeTitle",false));Toggle("正文",isOn:flag("scopeContent"))
                    }
                }
                if kind != .replace {
                    Section("网络与登录"){
                        field("请求头 JSON","header");field("登录地址","loginUrl");Toggle("启用 Cookie",isOn:flag("enabledCookieJar"))
                        if fields.str("loginUrl").hasPrefix("http") {NavigationLink("网页登录"){Browser(url:fields.str("loginUrl"))}}
                    }
                }
            }
            Section("调试"){
                TextField(kind == .source ? "搜索关键词":"测试文本",text:$search)
                Button(running ? "正在测试…":"测试规则"){test()}.disabled(running)
                if !debug.isEmpty {Text(debug).textSelection(.enabled).font(.caption.monospaced())}
                NavigationLink("请求日志"){LogView()}
            }
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
        }
        .navigationTitle("编辑"+kind.title).navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
            ToolbarItem(placement:.confirmationAction){Button("保存"){
                do {try lib.upsert(Config(kind,try values()),replacing:entry.id);dismiss()}catch{self.error=error.localizedDescription}
            }}
        }
    }
    func values()throws->Object {
        if mode==0 {return fields}
        guard let d=try parse(raw) as? Object else {throw Problem("需要 JSON 对象")}
        return d
    }
    func test() {
        running=true;debug=""
        Task{
            defer{running=false}
            do {
                let c=Config(kind,try values())
                try c.validate()
                if kind == .source {
                    let engine=lib.engine(c)
                    let books=try await engine.search(search)
                    debug="搜索 \(books.count) 本"
                    if let b=books.first {
                        debug+="\n"+b.name
                        let item=try await engine.details(b)
                        debug+="\n目录 \(item.chapters.count) 章"
                        if let first=item.chapters.first {debug+="\n"+String(try await engine.content(item.book,first).prefix(350))}
                    }
                } else if kind == .rss {debug=try await lib.engine(c).feed().prefix(5).map(\.title).joined(separator:"\n")}
                else {debug=LocalBooks.filtered(search,book:Book(name:"测试"),rules:[c])}
            }catch{debug+="\n"+error.localizedDescription}
        }
    }
}
struct LogView:View {
    @EnvironmentObject var lib:Library
    var body:some View {List(lib.logs.indices,id:\.self){i in Text(lib.logs[i]).font(.footnote.monospaced()).textSelection(.enabled)}.navigationTitle("请求日志").toolbar{Button("清空"){lib.logs=[]}}}
}

