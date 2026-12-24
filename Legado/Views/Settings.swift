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
            } header:{Text("在线小说")} footer:{Text("书源负责搜索小说、获取目录和正文。")}
            Section("内容与朗读") {
                ForEach([Kind.replace,.tts]){kind in
                    NavigationLink {ConfigList(kind:kind)} label:{
                        Label(kind.title+"管理",systemImage:kind.icon).badge(lib.sources(kind).count)
                    }
                }
            }
            Section("偏好设置"){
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

struct ReaderStylePanel:View {
    @EnvironmentObject var lib:Library
    @Binding var prefs:Preferences
    var onClose:()->Void

    @State private var draft:Preferences
    @State private var tab=0
    @State private var showFonts=false
    @State private var importFont=false
    @State private var importPaper=false
    @State private var names=[String]()
    @State private var error=""
    @State private var reset=false
    @State private var applyJob:Task<Void,Never>?

    init(prefs:Binding<Preferences>,onClose:@escaping ()->Void) {
        _prefs=prefs
        _draft=State(initialValue:prefs.wrappedValue)
        self.onClose=onClose
    }

    var body:some View {
        VStack(spacing:0) {
            headerBar
            Divider().opacity(0.4)
            ScrollView {
                VStack(spacing:12) {
                    if !error.isEmpty {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                    switch tab {
                    case 0: typographyTab
                    case 1: layoutTab
                    default: appearanceTab
                    }
                }
                .padding(.horizontal,16)
                .padding(.top,12)
                .padding(.bottom,28)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.primary)
        .background(.regularMaterial)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius:20,bottomLeadingRadius:0,bottomTrailingRadius:0,topTrailingRadius:20))
        .overlay(alignment:.top) {
            UnevenRoundedRectangle(topLeadingRadius:20,bottomLeadingRadius:0,bottomTrailingRadius:0,topTrailingRadius:20)
                .strokeBorder(Color.primary.opacity(0.1),lineWidth:0.5)
                .ignoresSafeArea(edges:.bottom)
        }
        .shadow(color:.black.opacity(0.16),radius:14,y:-4)
        .sheet(isPresented:$showFonts) {
            NavigationStack {
                FontPicker(selected:Binding(get:{draft.font},set:{draft.font=$0;commitNow()}),fonts:names)
                    .toolbar {
                        ToolbarItem(placement:.confirmationAction) {Button("完成"){showFonts=false}}
                    }
            }
        }
        .fileImporter(isPresented:$importFont,allowedContentTypes:[.font]) {handle($0,isFont:true)}
        .fileImporter(isPresented:$importPaper,allowedContentTypes:[.image]) {handle($0,isFont:false)}
        .confirmationDialog("恢复默认阅读样式？",isPresented:$reset,titleVisibility:.visible) {
            Button("恢复默认",role:.destructive) {restoreDefaults();commitNow()}
        }
        .onAppear {
            draft=prefs
            let imported=((try? FileManager.default.contentsOfDirectory(at:Library.folder("Fonts"),includingPropertiesForKeys:nil)) ?? []).compactMap(Style.register)
            names=Array(Set(imported+UIFont.familyNames.flatMap(UIFont.fontNames(forFamilyName:)))).sorted()
        }
        .onChange(of:draft) {scheduleApply()}
        .onDisappear {
            applyJob?.cancel()
            if prefs != draft {prefs=draft}
            lib.savePrefs(immediate:true)
        }
    }

    private var headerBar:some View {
        HStack(spacing:10) {
            HStack(spacing:4) {
                tabButton("排版",index:0)
                tabButton("版面",index:1)
                tabButton("外观",index:2)
            }
            .padding(3)
            .background(Color.primary.opacity(0.07),in:Capsule())

            Spacer()

            Button {reset=true} label:{
                Image(systemName:"arrow.counterclockwise")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width:30,height:30)
                    .background(Color.primary.opacity(0.07),in:Circle())
            }
            .accessibilityLabel("恢复默认")

            Button(action:onClose) {
                Image(systemName:"xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width:30,height:30)
                    .background(Color.primary.opacity(0.07),in:Circle())
            }
            .accessibilityLabel("关闭版面设置")
        }
        .padding(.horizontal,16)
        .padding(.vertical,10)
    }

    private func tabButton(_ title:String,index:Int)->some View {
        Button {
            withAnimation(.easeOut(duration:0.15)) {tab=index}
        } label:{
            Text(title)
                .font(.subheadline.weight(tab==index ? .semibold:.regular))
                .foregroundStyle(tab==index ? Color.white:Color.primary)
                .padding(.horizontal,14)
                .padding(.vertical,5)
                .background(tab==index ? Color.jade:Color.clear,in:Capsule())
        }
        .buttonStyle(.plain)
    }

    private var typographyTab:some View {
        VStack(spacing:12) {
            stepperSlider("字号",value:$draft.size,range:12...36,step:1,minusLabel:"A-",plusLabel:"A+")

            HStack(spacing:8) {
                Text("字体")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width:44,alignment:.leading)
                Button {showFonts=true} label:{
                    HStack(spacing:4) {
                        Text(draft.font.isEmpty ? "系统默认":draft.font)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength:2)
                        Image(systemName:"chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal,10)
                    .padding(.vertical,6)
                    .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                }
                .buttonStyle(.plain)
                Button {importFont=true} label:{
                    Label("导入",systemImage:"plus")
                        .font(.caption)
                        .padding(.horizontal,10)
                        .padding(.vertical,6)
                        .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                }
                .buttonStyle(.plain)
            }

            chipRow("字重",options:[(0,"常规"),(1,"粗体"),(2,"细体")],selection:Binding(
                get:{draft.weight},
                set:{draft.weight=$0;draft.bold=($0==1);commitNow()}
            ))

            stepperSlider("行距",value:$draft.spacing,range:0...24,step:1)
            stepperSlider("段距",value:$draft.paragraph,range:0...36,step:1)
            stepperSlider("字距",value:$draft.letterSpacing,range:-1...6,step:0.5)

            chipRow("缩进",options:[(0,"无"),(1,"1字"),(2,"2字"),(3,"3字"),(4,"4字")],selection:Binding(
                get:{Int(draft.indent.rounded())},
                set:{draft.indent=Double($0);commitNow()}
            ))

            HStack(spacing:8) {
                Text("文字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width:44,alignment:.leading)
                HStack(spacing:6) {
                    ForEach([(0,"原文"),(1,"简体"),(2,"繁体")],id:\.0) {val,label in
                        pillChip(label,active:draft.conversion==val) {
                            draft.conversion=val;commitNow()
                        }
                    }
                    Spacer(minLength:4)
                    pillChip("下划线",active:draft.underline) {
                        draft.underline.toggle();commitNow()
                    }
                }
            }
        }
    }

    private var layoutTab:some View {
        VStack(spacing:12) {
            chipRow("翻页",options:[(0,"滚动"),(1,"滑动"),(2,"覆盖"),(3,"仿真")],selection:Binding(
                get:{draft.turning},
                set:{draft.turning=$0;commitNow()}
            ))

            stepperSlider("左边距",value:$draft.marginLeft,range:0...60,step:2)
            stepperSlider("右边距",value:$draft.marginRight,range:0...60,step:2)
            stepperSlider("上边距",value:$draft.marginTop,range:0...60,step:2)
            stepperSlider("下边距",value:$draft.marginBottom,range:0...60,step:2)

            chipRow("标题",options:[(0,"靠左"),(1,"居中"),(2,"隐藏")],selection:Binding(
                get:{draft.titleMode},
                set:{draft.titleMode=$0;commitNow()}
            ))

            if draft.titleMode != 2 {
                stepperSlider("标题号",value:$draft.titleSize,range:12...32,step:1)
                stepperSlider("标题上",value:$draft.titleTop,range:0...40,step:2)
                stepperSlider("标题下",value:$draft.titleBottom,range:0...40,step:2)
            }

            HStack(spacing:8) {
                Text("屏幕")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width:44,alignment:.leading)
                HStack(spacing:6) {
                    ForEach([(0,"自动"),(1,"竖屏"),(2,"横屏")],id:\.0) {val,label in
                        pillChip(label,active:draft.direction==val) {
                            draft.direction=val;commitNow()
                        }
                    }
                    Spacer(minLength:4)
                    pillChip("隐状态栏",active:draft.hideStatus) {
                        draft.hideStatus.toggle();commitNow()
                    }
                }
            }
        }
    }

    private var appearanceTab:some View {
        VStack(spacing:14) {
            HStack(spacing:10) {
                ForEach(Style.themes.indices,id:\.self) {i in
                    let palette=Style.colors[i]
                    let active=draft.theme==i && draft.backgroundHex.isEmpty && draft.textHex.isEmpty
                    Button {
                        draft.theme=i
                        draft.backgroundHex=""
                        draft.textHex=""
                        commitNow()
                    } label:{
                        VStack(spacing:5) {
                            ZStack {
                                Circle()
                                    .fill(Color(uiColor:palette.0))
                                    .frame(width:42,height:42)
                                    .overlay(
                                        Circle().strokeBorder(active ? Color.jade:Color.primary.opacity(0.18),lineWidth:active ? 2.5:1)
                                    )
                                Text("Aa")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color(uiColor:palette.1))
                            }
                            Text(Style.themes[i])
                                .font(.caption2)
                                .foregroundStyle(active ? Color.jade:.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth:.infinity)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing:10) {
                ColorPicker(selection:Binding(
                    get:{Color(uiColor:Style.palette(draft).0)},
                    set:{draft.backgroundHex=UIColor($0).hex}
                ),supportsOpacity:false) {
                    Text("背景色").font(.caption)
                }
                .padding(.horizontal,10)
                .padding(.vertical,6)
                .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))

                ColorPicker(selection:Binding(
                    get:{Color(uiColor:Style.palette(draft).1)},
                    set:{draft.textHex=UIColor($0).hex}
                ),supportsOpacity:false) {
                    Text("文字色").font(.caption)
                }
                .padding(.horizontal,10)
                .padding(.vertical,6)
                .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))

                if !draft.backgroundHex.isEmpty || !draft.textHex.isEmpty {
                    Button("重置") {
                        draft.backgroundHex=""
                        draft.textHex=""
                        commitNow()
                    }
                    .font(.caption)
                    .padding(.horizontal,10)
                    .padding(.vertical,8)
                    .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing:8) {
                Text("背景图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width:44,alignment:.leading)
                Button {importPaper=true} label:{
                    Label("选择图片",systemImage:"photo")
                        .font(.caption)
                        .padding(.horizontal,12)
                        .padding(.vertical,7)
                        .background(Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                }
                .buttonStyle(.plain)

                if !draft.background.isEmpty {
                    Button(role:.destructive) {
                        draft.background=""
                        try? FileManager.default.removeItem(at:Library.root.appendingPathComponent("paper.jpg"))
                        commitNow()
                    } label:{
                        Text("清除")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(.horizontal,12)
                            .padding(.vertical,7)
                            .background(Color.red.opacity(0.1),in:RoundedRectangle(cornerRadius:8))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            stepperSlider("透明度",value:$draft.backgroundAlpha,range:0...100,step:5,unit:"%")
        }
    }

    private func stepperSlider(_ label:String,value:Binding<Double>,range:ClosedRange<Double>,step:Double,minusLabel:String="-",plusLabel:String="+",unit:String="")->some View {
        HStack(spacing:8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width:44,alignment:.leading)

            Button {
                let next=max(range.lowerBound,((value.wrappedValue-step)/step).rounded()*step)
                value.wrappedValue=next
                commitNow()
            } label:{
                Text(minusLabel)
                    .font(.caption.weight(.semibold))
                    .frame(width:30,height:26)
                    .background(Color.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue <= range.lowerBound)

            Slider(value:value,in:range,step:step)
                .tint(.jade)

            Button {
                let next=min(range.upperBound,((value.wrappedValue+step)/step).rounded()*step)
                value.wrappedValue=next
                commitNow()
            } label:{
                Text(plusLabel)
                    .font(.caption.weight(.semibold))
                    .frame(width:30,height:26)
                    .background(Color.primary.opacity(0.08),in:RoundedRectangle(cornerRadius:7))
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue >= range.upperBound)

            Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))))\(unit)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width:34,alignment:.trailing)
        }
    }

    private func chipRow(_ label:String,options:[(Int,String)],selection:Binding<Int>)->some View {
        HStack(spacing:8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width:44,alignment:.leading)
            HStack(spacing:6) {
                ForEach(options,id:\.0) {val,text in
                    pillChip(text,active:selection.wrappedValue==val) {
                        selection.wrappedValue=val
                    }
                }
            }
            Spacer(minLength:0)
        }
    }

    private func pillChip(_ text:String,active:Bool,action:@escaping ()->Void)->some View {
        Button(action:action) {
            Text(text)
                .font(.caption)
                .foregroundStyle(active ? Color.white:Color.primary)
                .padding(.horizontal,10)
                .padding(.vertical,5)
                .background(active ? Color.jade:Color.primary.opacity(0.08),in:Capsule())
        }
        .buttonStyle(.plain)
    }

    private func commitNow() {
        applyJob?.cancel()
        prefs=draft
    }

    private func scheduleApply() {
        applyJob?.cancel()
        let value=draft
        applyJob=Task {
            do {try await Task.sleep(for:.milliseconds(80))} catch {return}
            guard !Task.isCancelled else {return}
            prefs=value
        }
    }

    private func restoreDefaults() {
        let base=Preferences()
        draft.size=base.size;draft.spacing=base.spacing;draft.paragraph=base.paragraph;draft.bold=base.bold;draft.hideStatus=base.hideStatus;draft.font=base.font
        draft.theme=base.theme;draft.background=base.background;draft.conversion=base.conversion;draft.turning=base.turning;draft.direction=base.direction
        draft.letterSpacing=base.letterSpacing;draft.indent=base.indent
        draft.marginTop=base.marginTop;draft.marginBottom=base.marginBottom;draft.marginLeft=base.marginLeft;draft.marginRight=base.marginRight
        draft.weight=base.weight;draft.underline=base.underline
        draft.titleMode=base.titleMode;draft.titleSize=base.titleSize;draft.titleTop=base.titleTop;draft.titleBottom=base.titleBottom
        draft.backgroundHex=base.backgroundHex;draft.textHex=base.textHex;draft.backgroundAlpha=base.backgroundAlpha
        try? FileManager.default.removeItem(at:Library.root.appendingPathComponent("paper.jpg"))
    }

    private func handle(_ result:Result<URL,Error>,isFont:Bool) {
        error=""
        do {
            let url=try result.get()
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            if isFont {
                let target=try Library.folder("Fonts").appendingPathComponent(url.lastPathComponent)
                if !FileManager.default.fileExists(atPath:target.path) {try FileManager.default.copyItem(at:url,to:target)}
                guard let name=Style.register(target) else {throw Problem("请选择有效的 TTF 或 OTF 字体")}
                if !names.contains(name) {names.insert(name,at:0)}
                draft.font=name
                commitNow()
            } else {
                guard let image=UIImage(contentsOfFile:url.path),let data=image.jpegData(compressionQuality:0.87) else {throw Problem("无法读取图片")}
                try data.write(to:Library.root.appendingPathComponent("paper.jpg"),options:.atomic)
                draft.background=UUID().uuidString
                commitNow()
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

            本地书籍和阅读记录保存在设备上。访问书源时会向对应网站发出请求。在线朗读会把正文片段发送给您选择的服务商。请优先使用 HTTPS 并仅导入可信配置。
            """)
            NavigationLink("GNU GPL 3.0"){license("GPL")}
            NavigationLink("第三方许可证"){license("ThirdParty")}
        }.navigationTitle("关于阅读")
    }
    func license(_ name:String)->some View {
        ScrollView{Text(Bundle.main.url(forResource:name,withExtension:"txt").flatMap{try? String(contentsOf:$0,encoding:.utf8)} ?? "").font(.caption.monospaced()).textSelection(.enabled).padding()}
    }
}
