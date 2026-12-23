import SwiftUI
import UniformTypeIdentifiers
import MarkdownUI
import WebKit

struct SettingsHome:View {
    @EnvironmentObject var lib:Library
    @State private var clear=false
    var body:some View {
        List {
            Section {
                NavigationLink {History()} label:{
                    HStack(spacing:16) {
                        Image(systemName:"book.pages.fill").font(.title).foregroundStyle(.white).frame(width:58,height:58).background(Color.jade.gradient,in:RoundedRectangle(cornerRadius:15))
                        VStack(alignment:.leading,spacing:6) {
                            Text("阅读记录").font(.headline)
                            Text("书架 \(lib.books.count) 本  ·  读过 \(lib.books.filter{$0.time>0}.count) 本  ·  书签 \(lib.marks.count) 条").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical,6)
                }
            }
            Section("内容与朗读") {
                ForEach(Kind.allCases){kind in
                    NavigationLink {ConfigList(kind:kind)} label:{
                        Label(kind.title+"管理",systemImage:kind.icon).badge(lib.sources(kind).count)
                    }
                }
            }
            Section("偏好设置"){
                NavigationLink {ReaderSettings().navigationTitle("阅读设置")} label:{Label("阅读设置与字体",systemImage:"textformat.size")}
                Picker(selection:$lib.prefs.appearance){Text("跟随系统").tag(0);Text("浅色").tag(1);Text("深色").tag(2)} label:{Label("外观",systemImage:"circle.lefthalf.filled")}
                NavigationLink {BackupView()} label:{Label("备份与 WebDAV",systemImage:"icloud")}
                Button{clear=true}label:{Label("清理在线缓存",systemImage:"trash").foregroundStyle(.primary)}
            }
            Section {
                NavigationLink {LogView()} label:{Label("请求日志",systemImage:"list.bullet.rectangle")}
                NavigationLink {About()} label:{Label("关于阅读",systemImage:"info.circle")}
            }
        }.navigationTitle("我的")
        .confirmationDialog("清除在线章节和请求缓存？本地书籍与进度会保留。",isPresented:$clear,titleVisibility:.visible) {
            Button("清理",role:.destructive){lib.perform{try lib.store.clearCache();URLCache.shared.removeAllCachedResponses();lib.message="已清理缓存"}}
        }
    }
}
struct History:View {
    @EnvironmentObject var lib:Library
    var body:some View {
        let read=lib.books.filter{$0.time>0}.sorted{$0.time>$1.time}
        List(read){b in
            Button{lib.reading=b} label:{
                HStack(spacing:15){
                    Cover(book:b,width:47)
                    VStack(alignment:.leading,spacing:4){
                        Text(b.name).font(.headline)
                        Text("第 \(b.index+1) / \(b.count) 章").foregroundStyle(.secondary)
                        Text(Date(timeIntervalSince1970:Double(b.time)/1000),format:.dateTime.year().month().day().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.buttonStyle(.plain)
        }.overlay{if read.isEmpty {ContentUnavailableView("还没有阅读记录",systemImage:"clock")}}.navigationTitle("阅读记录")
    }
}

struct ReaderSettings:View {
    @EnvironmentObject var lib:Library
    @State private var font=false
    @State private var paper=false
    @State private var names=[String]()
    @State private var error=""
    var body:some View {
        Form {
            Section {
                let t=Style.colors[lib.prefs.theme]
                Text("翻开书页，窗外的雨声渐渐远去。\n在这里，找到适合自己的阅读节奏。")
                    .font(Font(Style.font(lib.prefs))).lineSpacing(lib.prefs.spacing).padding(.vertical,12)
                    .foregroundStyle(Color(uiColor:t.1)).listRowBackground(Color(uiColor:t.0))
            }
            Section("排版") {
                Picker("字体",selection:$lib.prefs.font) {Text("系统默认").tag("");ForEach(names,id:\.self){Text($0)}}
                Button("导入字体",systemImage:"plus.circle"){font=true}
                Toggle("加粗",isOn:$lib.prefs.bold)
                adjust("字号",$lib.prefs.size,13...40)
                adjust("行距",$lib.prefs.spacing,0...24)
                adjust("段距",$lib.prefs.paragraph,0...40)
                Picker("简繁转换",selection:$lib.prefs.conversion){Text("原文").tag(0);Text("简体").tag(1);Text("繁体").tag(2)}
            }
            Section("背景与颜色") {
                Picker("主题",selection:$lib.prefs.theme){ForEach(Style.themes.indices,id:\.self){i in Text(Style.themes[i]).tag(i)}}
                Button("选择背景图片",systemImage:"photo"){paper=true}
                if !lib.prefs.background.isEmpty {Button("移除背景图片"){lib.prefs.background=""}}
            }
            Section("翻页") {
                Picker("翻页方式",selection:$lib.prefs.turning){
                    Text("滚动").tag(0);Text("滑动").tag(1);Text("覆盖").tag(2);Text("仿真").tag(3)
                }.pickerStyle(.segmented)
                Picker("屏幕方向",selection:$lib.prefs.direction){Text("自动").tag(0);Text("竖屏").tag(1);Text("横屏").tag(2)}
                Toggle("隐藏状态栏",isOn:$lib.prefs.hideStatus)
                Text("轻点中间显示菜单。滚动时在顶部或底部继续拖动切章，分页时轻点两侧翻页。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onAppear{names=UIFont.familyNames.flatMap{UIFont.fontNames(forFamilyName:$0)}.sorted()}
        .fileImporter(isPresented:$font,allowedContentTypes:[.font]){result in handle(result,isFont:true)}
        .fileImporter(isPresented:$paper,allowedContentTypes:[.image]){result in handle(result,isFont:false)}
        .alert("无法导入",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){Button("好"){}}message:{Text(error)}
    }
    func adjust(_ label:String,_ binding:Binding<Double>,_ range:ClosedRange<Double>)->some View {
        HStack{Text(label);Slider(value:binding,in:range,step:1);Text("\(Int(binding.wrappedValue))").monospacedDigit().foregroundStyle(.secondary)}
    }
    func handle(_ result:Result<URL,Error>,isFont:Bool) {
        do{
            let url=try result.get()
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            if isFont {
                let target=try Library.folder("Fonts").appendingPathComponent(url.lastPathComponent)
                if !FileManager.default.fileExists(atPath:target.path){try FileManager.default.copyItem(at:url,to:target)}
                guard let name=Style.register(target) else {throw Problem("请选择有效的 TTF 或 OTF 字体")}
                if !names.contains(name){names.insert(name,at:0)}
                lib.prefs.font=name
            } else {
                guard let image=UIImage(contentsOfFile:url.path),let data=image.jpegData(compressionQuality:0.87) else {throw Problem("无法读取图片")}
                try data.write(to:Library.root.appendingPathComponent("paper.jpg"),options:.atomic)
                lib.prefs.background=UUID().uuidString
            }
        } catch {self.error=error.localizedDescription}
    }
}
struct BackupView:View {
    @EnvironmentObject var lib:Library
    @State private var share:ExportFile?
    @State private var account=""
    @State private var password=""
    @State private var base=""
    @State private var backups=[String]()
    @State private var confirm=false
    var body:some View {
        Form {
            Section {
                Button("导出备份 ZIP",systemImage:"square.and.arrow.up"){
                    lib.perform("正在备份"){share=try ExportFile(url:lib.backup())}
                }
                ImportMenu(showLabel:true)
            } header:{Text("本地备份与恢复")}footer:{Text("备份包含书架、阅读设置、书签、配置和本地书籍。请妥善保管文件。钥匙串中的凭据不会导出。")}
            Section("WebDAV") {
                TextField("完整目录地址 https://…",text:$base).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField("账号",text:$account).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("应用密码",text:$password)
                Button("保存并连接"){lib.perform("正在连接"){let dav=try save();backups=try await dav.list();lib.message="连接成功，找到 \(backups.count) 个备份"}}
                Toggle("打开和关闭书籍时同步进度",isOn:$lib.prefs.autoSync)
                Button("同步全部阅读进度"){
                    lib.perform("正在同步"){_ = try save();for b in lib.books {try await lib.sync(b)};lib.message="已同步阅读进度"}
                }
                Button("上传备份"){confirm=true}
                Button("刷新远端备份列表"){lib.perform("正在获取"){backups=try await save().list()}}
            }
            if !backups.isEmpty {
                Section("选择备份以预览恢复") {
                    ForEach(backups,id:\.self){name in Button(name.removingPercentEncoding ?? name){
                        lib.perform("正在下载"){
                            let (data,_)=try await save().request("GET",name)
                            let file=URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".zip")
                            try data.write(to:file);defer{try? FileManager.default.removeItem(at:file)}
                            try await lib.importFile(file)
                        }
                    }}
                }
            }
        }.navigationTitle("备份与同步").navigationBarTitleDisplayMode(.inline)
        .onAppear{base=lib.prefs.davURL;readAccount()}
        .onChange(of:base){readAccount();backups=[]}
        .sheet(item:$share){item in ShareSheet(url:item.url)}
        .confirmationDialog("上传包含本地书籍和配置的备份至当前 WebDAV 目录？",isPresented:$confirm,titleVisibility:.visible) {
            Button("上传"){
                lib.perform("正在上传"){
                    let dav=try save()
                    let path=try lib.backup()
                    defer {try? FileManager.default.removeItem(at:path)}
                    _=try await dav.request("PUT",path.lastPathComponent,bytes:Data(contentsOf:path))
                    backups=try await dav.list()
                }
            }
        }
    }
    func readAccount(){
        let parts=Vault.read("dav:"+base.trimmed).split(separator:":",maxSplits:1,omittingEmptySubsequences:false)
        account=parts.first.map(String.init) ?? "";password=parts.count>1 ? String(parts[1]):""
    }
    func save()throws->DAV {
        let url=base.trimmed
        _=try DAV(url)
        try Vault.set(account.isEmpty ? "":account+":"+password,for:"dav:"+url)
        lib.prefs.davURL=url
        return try DAV(url)
    }
}
struct About:View {
    var body:some View {
        List {
            Markdown("""
            ## 阅读 · Legado
            基于 [ElliotTao/legado](https://github.com/ElliotTao/legado) 与开源阅读贡献者的工作开发。应用不内置小说书源。

            本地书籍和阅读记录保存在设备上。访问书源和订阅源时会向对应网站发出请求。在线朗读会把正文片段发送给您选择的服务商。请优先使用 HTTPS 并仅导入可信配置。
            """)
            NavigationLink("GNU GPL 3.0"){license("GPL")}
            NavigationLink("第三方许可证"){license("ThirdParty")}
        }.navigationTitle("关于阅读")
    }
    func license(_ name:String)->some View {
        ScrollView{Text(Bundle.main.url(forResource:name,withExtension:"txt").flatMap{try? String(contentsOf:$0,encoding:.utf8)} ?? "").font(.caption.monospaced()).textSelection(.enabled).padding()}
    }
}

