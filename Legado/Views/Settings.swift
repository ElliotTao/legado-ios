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
            Section {
                NavigationLink {ConfigList(kind:.source)} label:{Label("书源管理",systemImage:Kind.source.icon).badge(lib.sources(.source).count)}
            } header:{Text("在线小说")} footer:{Text("书源负责搜索小说、获取目录和正文。它和 RSS 订阅源分开管理。")}
            Section {
                NavigationLink {ConfigList(kind:.rss)} label:{Label("RSS 订阅源",systemImage:Kind.rss.icon).badge(lib.sources(.rss).count)}
            } header:{Text("文章订阅")} footer:{Text("RSS 订阅源是文章网站的订阅入口，可拉取 RSS 或 Atom 文章。它不是小说书源。不开启订阅功能时可以不添加任何订阅源。")}
            Section("内容与朗读") {
                ForEach([Kind.replace,.tts]){kind in
                    NavigationLink {ConfigList(kind:kind)} label:{
                        Label(kind.title+"管理",systemImage:kind.icon).badge(lib.sources(kind).count)
                    }
                }
            }
            Section("偏好设置"){
                NavigationLink {ReaderSettings(prefs:$lib.prefs)} label:{Label("阅读设置与字体",systemImage:"textformat.size")}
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
    @Binding var prefs:Preferences
    @State private var draft:Preferences
    @State private var font=false
    @State private var paper=false
    @State private var names=[String]()
    @State private var error=""
    @State private var reset=false
    @State private var applyJob:Task<Void,Never>?
    var previewTitle:String
    var previewText:String
    private let infoOptions:[(Int,String)]=[(0,"不显示"),(1,"书名"),(2,"时间"),(3,"电量图标"),(4,"页码"),(5,"阅读进度"),(6,"页码与进度"),(7,"章节名"),(8,"时间与电量"),(10,"电量百分比"),(11,"总进度")]
    init(prefs:Binding<Preferences>,previewTitle:String="第一章　风从海上来",previewText:String="清晨的阳光落在书页上。海风轻轻穿过窗台，远处的潮声一阵接着一阵。\n\n他合上书，抬头望向熟悉的小镇。今天的故事，才刚刚开始。") {
        _prefs=prefs;_draft=State(initialValue:prefs.wrappedValue);self.previewTitle=previewTitle;self.previewText=previewText
    }
    var body:some View {
        Form {
            Section {preview} header:{Text("实时预览")} footer:{Text("调整时会同步预览，并在阅读页保留当前阅读位置。").font(.caption)}
            Section("文字排版") {
                NavigationLink {
                    FontPicker(selected:$draft.font,fonts:names)
                } label:{LabeledContent("字体",value:draft.font.isEmpty ? "系统默认":draft.font)}
                Button("导入字体",systemImage:"plus.circle"){font=true}
                Picker("字重",selection:Binding(get:{draft.weight},set:{draft.weight=$0;draft.bold=$0==1})) {Text("常规").tag(0);Text("粗体").tag(1);Text("细体").tag(2)}
                adjust("字号",$draft.size,13...40,"pt")
                adjust("字间距",$draft.letterSpacing,-1...4,"pt")
                adjust("行距",$draft.spacing,0...40,"pt")
                adjust("段距",$draft.paragraph,0...48,"pt")
                adjust("首行缩进",$draft.indent,0...4,"字")
                Toggle("正文下划线",isOn:$draft.underline)
                Picker("简繁转换",selection:$draft.conversion){Text("原文").tag(0);Text("简体").tag(1);Text("繁体").tag(2)}
            }
            Section("正文边距") {
                adjust("上边距",$draft.marginTop,0...48,"pt")
                adjust("下边距",$draft.marginBottom,0...48,"pt")
                adjust("左边距",$draft.marginLeft,0...48,"pt")
                adjust("右边距",$draft.marginRight,0...48,"pt")
            }
            Section("章节标题") {
                Picker("位置",selection:$draft.titleMode){Text("靠左").tag(0);Text("居中").tag(1);Text("隐藏").tag(2)}
                adjust("标题字号",$draft.titleSize,14...32,"pt")
                adjust("上方间距",$draft.titleTop,0...40,"pt")
                adjust("下方间距",$draft.titleBottom,0...40,"pt")
            }
            Section("页眉") {
                Toggle("显示页眉",isOn:$draft.showHeader)
                infoPicker("左侧",selection:$draft.headerLeft)
                infoPicker("中间",selection:$draft.headerCenter)
                infoPicker("右侧",selection:$draft.headerRight)
                adjust("上内边距",$draft.headerTop,0...32,"pt")
                adjust("下内边距",$draft.headerBottom,0...32,"pt")
                adjust("左内边距",$draft.headerLeftMargin,0...40,"pt")
                adjust("右内边距",$draft.headerRightMargin,0...40,"pt")
                Toggle("分隔线",isOn:$draft.showHeaderLine)
            }
            Section("页脚") {
                Toggle("显示页脚",isOn:$draft.showFooter)
                infoPicker("左侧",selection:$draft.footerLeft)
                infoPicker("中间",selection:$draft.footerCenter)
                infoPicker("右侧",selection:$draft.footerRight)
                adjust("上内边距",$draft.footerTop,0...32,"pt")
                adjust("下内边距",$draft.footerBottom,0...32,"pt")
                adjust("左内边距",$draft.footerLeftMargin,0...40,"pt")
                adjust("右内边距",$draft.footerRightMargin,0...40,"pt")
                Toggle("分隔线",isOn:$draft.showFooterLine)
            }
            Section("背景与翻页") {
                Picker("主题",selection:$draft.theme){ForEach(Style.themes.indices,id:\.self){i in Text(Style.themes[i]).tag(i)}}
                ColorPicker("背景颜色",selection:Binding(get:{Color(uiColor:UIColor(hex:draft.backgroundHex) ?? Style.colors[min(max(draft.theme,0),Style.colors.count-1)].0)},set:{draft.backgroundHex=UIColor($0).hex}),supportsOpacity:false)
                ColorPicker("文字颜色",selection:Binding(get:{Color(uiColor:UIColor(hex:draft.textHex) ?? Style.colors[min(max(draft.theme,0),Style.colors.count-1)].1)},set:{draft.textHex=UIColor($0).hex}),supportsOpacity:false)
                adjust("背景透明度",$draft.backgroundAlpha,0...100,"%")
                Button("使用当前主题默认颜色"){draft.backgroundHex="";draft.textHex=""}
                Button("选择背景图片",systemImage:"photo"){paper=true}
                if !draft.background.isEmpty {Button("移除背景图片"){draft.background=""}}
                Picker("翻页方式",selection:$draft.turning){
                    Text("滚动").tag(0);Text("滑动").tag(1);Text("覆盖").tag(2);Text("仿真").tag(3)
                }.pickerStyle(.segmented)
                Picker("屏幕方向",selection:$draft.direction){Text("自动").tag(0);Text("竖屏").tag(1);Text("横屏").tag(2)}
                Toggle("隐藏状态栏",isOn:$draft.hideStatus)
                Text("轻点中间显示菜单。滚动时在顶部或底部继续拖动切章，分页时轻点两侧翻页。").font(.footnote).foregroundStyle(.secondary)
            }
            Section {Button("恢复阅读设置默认值",role:.destructive){reset=true}} footer:{Text("重置会立即调整预览和当前阅读页。").font(.caption)}
        }
        .onAppear{names=UIFont.familyNames.flatMap{UIFont.fontNames(forFamilyName:$0)}.sorted()}
        .onChange(of:draft){scheduleApply()}
        .onDisappear {applyJob?.cancel();prefs=draft;lib.savePrefs(immediate:true)}
        .alert("恢复阅读设置默认值？",isPresented:$reset){Button("取消",role:.cancel){};Button("恢复默认",role:.destructive){restoreDefaults()}} message:{Text("这会重置排版、边距、颜色、页眉页脚和翻页方式，不会更改朗读引擎或 WebDAV。")}
        .fileImporter(isPresented:$font,allowedContentTypes:[.font]){result in handle(result,isFont:true)}
        .fileImporter(isPresented:$paper,allowedContentTypes:[.image]){result in handle(result,isFont:false)}
        .alert("无法导入",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){Button("好"){}}message:{Text(error)}
    }
    var preview:some View {
        let colors=Style.palette(draft)
        let indented=previewText.replacingOccurrences(of:"\n",with:"\n"+String(repeating:"　",count:max(0,min(4,Int(draft.indent)))))
        return VStack(alignment:.leading,spacing:0) {
            if draft.showHeader {
                HStack(spacing:4) {
                    previewInfo(draft.headerLeft,.leading)
                    previewInfo(draft.headerCenter,.center)
                    previewInfo(draft.headerRight,.trailing)
                }.padding(.top,draft.headerTop).padding(.bottom,draft.headerBottom).padding(.leading,draft.headerLeftMargin).padding(.trailing,draft.headerRightMargin)
                if draft.showHeaderLine {Divider().padding(.horizontal,draft.headerLeftMargin)}
            }
            if draft.titleMode != 2 {Text(previewTitle).font(.system(size:draft.titleSize,weight:draft.weight == 1 ? .semibold:.regular)).frame(maxWidth:.infinity,alignment:draft.titleMode == 1 ? .center:.leading).padding(.top,draft.titleTop).padding(.bottom,draft.titleBottom)}
            Text(indented).font(Font(Style.font(draft))).tracking(draft.letterSpacing).lineSpacing(draft.spacing).underline(draft.underline).padding(.top,draft.marginTop).padding(.bottom,draft.marginBottom).padding(.leading,draft.marginLeft).padding(.trailing,draft.marginRight)
            if draft.showFooter {
                if draft.showFooterLine {Divider().padding(.horizontal,draft.footerLeftMargin)}
                HStack(spacing:4) {
                    previewInfo(draft.footerLeft,.leading)
                    previewInfo(draft.footerCenter,.center)
                    previewInfo(draft.footerRight,.trailing)
                }.padding(.top,draft.footerTop).padding(.bottom,draft.footerBottom).padding(.leading,draft.footerLeftMargin).padding(.trailing,draft.footerRightMargin)
            }
        }.font(.caption2).foregroundStyle(Color(uiColor:colors.1)).frame(maxWidth:.infinity,alignment:.leading)
            .background {
                Color(uiColor:colors.0)
                if !draft.background.isEmpty,let image=UIImage(contentsOfFile:Library.root.appendingPathComponent("paper.jpg").path) {
                    Image(uiImage:image).resizable().scaledToFill().opacity(draft.backgroundAlpha/100).clipped()
                }
            }.clipShape(RoundedRectangle(cornerRadius:10)).listRowInsets(EdgeInsets(top:8,leading:0,bottom:8,trailing:0))
    }
    func previewInfo(_ value:Int,_ alignment:HorizontalAlignment)->some View {
        let text:String=switch value {
        case 1:"阅读"
        case 2:"09:41"
        case 3:"🔋 100%"
        case 4:"1 / 24"
        case 5:"4%"
        case 6:"1 / 24 · 4%"
        case 7:previewTitle
        case 8:"09:41 · 🔋"
        case 9:"09:41 · 🔋 100%"
        case 10:"🔋 100%"
        case 11:"4%"
        default:""
        }
        let frame:Alignment=alignment == .leading ? .leading:alignment == .trailing ? .trailing:.center
        return Text(text).lineLimit(1).frame(maxWidth:.infinity,alignment:frame)
    }
    func adjust(_ label:String,_ binding:Binding<Double>,_ range:ClosedRange<Double>,_ unit:String)->some View {
        HStack(spacing:8){Text(label).frame(width:80,alignment:.leading);Slider(value:binding,in:range,step:1);Text("\(binding.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))) \(unit)").monospacedDigit().font(.caption).foregroundStyle(.secondary).frame(width:58,alignment:.trailing)}
    }
    func infoPicker(_ label:String,selection:Binding<Int>)->some View {
        Picker(label,selection:selection){ForEach(infoOptions,id:\.0){value,name in Text(name).tag(value)}}
    }
    func scheduleApply() {
        applyJob?.cancel()
        let value=draft
        applyJob=Task {
            do {try await Task.sleep(for:.milliseconds(100))} catch {return}
            guard !Task.isCancelled else{return}
            prefs=value
        }
    }
    func restoreDefaults() {
        let base=Preferences()
        draft.size=base.size;draft.spacing=base.spacing;draft.paragraph=base.paragraph;draft.bold=base.bold;draft.hideStatus=base.hideStatus;draft.font=base.font
        draft.theme=base.theme;draft.background=base.background;draft.conversion=base.conversion;draft.turning=base.turning;draft.direction=base.direction
        draft.letterSpacing=base.letterSpacing;draft.indent=base.indent
        draft.marginTop=base.marginTop;draft.marginBottom=base.marginBottom;draft.marginLeft=base.marginLeft;draft.marginRight=base.marginRight
        draft.weight=base.weight;draft.underline=base.underline
        draft.titleMode=base.titleMode;draft.titleSize=base.titleSize;draft.titleTop=base.titleTop;draft.titleBottom=base.titleBottom
        draft.showHeader=base.showHeader;draft.showFooter=base.showFooter;draft.showHeaderLine=base.showHeaderLine;draft.showFooterLine=base.showFooterLine
        draft.headerLeft=base.headerLeft;draft.headerCenter=base.headerCenter;draft.headerRight=base.headerRight
        draft.footerLeft=base.footerLeft;draft.footerCenter=base.footerCenter;draft.footerRight=base.footerRight
        draft.headerTop=base.headerTop;draft.headerBottom=base.headerBottom;draft.headerLeftMargin=base.headerLeftMargin;draft.headerRightMargin=base.headerRightMargin
        draft.footerTop=base.footerTop;draft.footerBottom=base.footerBottom;draft.footerLeftMargin=base.footerLeftMargin;draft.footerRightMargin=base.footerRightMargin
        draft.backgroundHex=base.backgroundHex;draft.textHex=base.textHex;draft.backgroundAlpha=base.backgroundAlpha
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
                draft.font=name
            } else {
                guard let image=UIImage(contentsOfFile:url.path),let data=image.jpegData(compressionQuality:0.87) else {throw Problem("无法读取图片")}
                try data.write(to:Library.root.appendingPathComponent("paper.jpg"),options:.atomic)
                draft.background=UUID().uuidString
            }
        } catch {self.error=error.localizedDescription}
    }
}
struct FontPicker:View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selected:String
    let fonts:[String]
    @State private var search=""
    private var results:[String] {search.isEmpty ? fonts:fonts.filter{$0.localizedCaseInsensitiveContains(search)}}
    var body:some View {
        List {
            Button {selected="";dismiss()} label:{LabeledContent("系统默认",value:selected.isEmpty ? "✓":"")}
            ForEach(results,id:\.self){name in
                Button {selected=name;dismiss()} label:{LabeledContent(name,value:selected==name ? "✓":"").font(.custom(name,size:17))}
            }
        }.navigationTitle("选择字体").searchable(text:$search,prompt:"搜索字体").navigationBarTitleDisplayMode(.inline)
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

