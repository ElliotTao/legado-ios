import SwiftUI

enum Panel:String,Identifiable {case contents="目录",marks="书签与评论",search="正文搜索",style="阅读设置",speech="朗读",replace="净化规则";var id:String{rawValue}}
struct ReaderView:View {
    @EnvironmentObject var lib:Library
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var phase
    @StateObject private var audio=Narration()
    @State var book:Book
    @State private var chapters=[Chapter]()
    @State private var raw=""
    @State private var text=""
    @State private var rendered=NSAttributedString(string:"")
    @State private var ranges=[NSRange]()
    @State private var size=CGSize.zero
    @State private var images=[String:UIImage]()
    @State private var panel:Panel?
    @State private var jump=0
    @State private var menu=true
    @State private var loading=true
    @State private var error=""
    @State private var request:Task<Void,Never>?
    @State private var renderJob:Task<Void,Never>?
    @State private var saveJob:Task<Void,Never>?
    @State private var confirm=false
    @State private var note=""
    @State private var query=""
    @State private var found=[Mark]()
    @State private var searching=false
    @State private var backwards=false
    @State private var sheetMessage=""
    var prefs:Preferences {lib.prefs}
    var title:String {chapters.indices.contains(book.index) ? LocalBooks.filtered(chapters[book.index].title,book:book,rules:lib.sources(.replace),title:true):book.name}
    var theme:(UIColor,UIColor) {Style.palette(prefs)}
    var page:Int {ranges.lastIndex(where:{$0.location<=book.offset}) ?? 0}
    var voice:VoiceConfig? {lib.config(prefs.engine).map{VoiceConfig($0)}}
    var highlight:NSRange? {audio.segment.map{NSRange(location:$0.offset,length:$0.text.utf16.count)}}
    var body:some View {
        VStack(spacing:4) {
            header
            if prefs.showHeader {readerHeader}
            GeometryReader {proxy in
                ZStack {
                    if loading {ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
                    else if !error.isEmpty {ContentUnavailableView {Label("无法打开章节",systemImage:"exclamationmark.book.closed")}description:{Text(error)}actions:{Button("重新加载"){load(book.index,offset:book.offset)}}}
                    else {pages}
                }.onChange(of:proxy.size,initial:true){size=proxy.size;scheduleRender()}
            }
            .padding(.leading,prefs.marginLeft).padding(.trailing,prefs.marginRight)
            .padding(.top,prefs.marginTop).padding(.bottom,prefs.marginBottom)
            if prefs.showFooter {readerFooter}
            footer
        }
        .foregroundStyle(Color(uiColor:theme.1))
        .background {Color(uiColor:theme.0).ignoresSafeArea().overlay {
            if !prefs.background.isEmpty,let image=UIImage(contentsOfFile:Library.root.appendingPathComponent("paper.jpg").path) {
                GeometryReader {proxy in Image(uiImage:image).resizable().scaledToFill().frame(width:proxy.size.width,height:proxy.size.height).clipped().opacity(prefs.backgroundAlpha/100)}.ignoresSafeArea()
            }
        }}
        .statusBarHidden(prefs.hideStatus)
        .sheet(item:$panel) {item in
            NavigationStack{panelView(item).navigationTitle(item.rawValue).navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){panel=nil}}}}
        }
        .alert("朗读失败",isPresented:Binding(get:{audio.error != nil},set:{if !$0 {audio.error=nil}})){Button("好"){}}message:{Text(audio.error ?? "")}
        .alert("在线朗读",isPresented:$confirm) {
            Button("取消",role:.cancel){}
            Button("继续"){if let v=voice {UserDefaults.standard.set(true,forKey:v.consentKey)};speak()}
        }message:{Text("朗读正文将分段发送至 \(voice?.name ?? "")，可能产生费用。")}
        .task {await begin()}
        .onAppear {UIDevice.current.isBatteryMonitoringEnabled=true}
        .onChange(of:prefs){old,new in
            if old.direction != new.direction {AppDelegate.orient(new.direction)}
            let needsReflow=old.size != new.size || old.spacing != new.spacing || old.paragraph != new.paragraph || old.letterSpacing != new.letterSpacing || old.indent != new.indent || old.turning != new.turning || old.font != new.font || old.weight != new.weight || old.bold != new.bold || old.conversion != new.conversion || old.theme != new.theme || old.textHex != new.textHex
            if needsReflow {scheduleRender()}
            if audio.active && (old.engine != new.engine || old.speed != new.speed || old.minutes != new.minutes) {audio.stop()}
        }
        .onChange(of:audio.segment){_,s in if let s {move(s.offset)}}
        .onChange(of:phase){if phase != .active {save()}}
        .onDisappear {
            request?.cancel();renderJob?.cancel();saveJob?.cancel();audio.stop();audio.onEnd=nil;audio.skip=nil;save()
            AppDelegate.orient(0);UIDevice.current.isBatteryMonitoringEnabled=false
            if prefs.autoSync {let b=book;lib.perform{try await lib.sync(b)}}
        }
    }
    var header:some View {
        HStack {
            if menu {Button{dismiss()}label:{Image(systemName:"chevron.down").frame(width:38,height:38)}}
            if prefs.titleMode != 2 {Text(title).lineLimit(1).font(.system(size:prefs.titleSize,weight:prefs.weight == 1 ? .semibold:.regular)).frame(maxWidth:.infinity,alignment:prefs.titleMode == 1 ? .center:.leading).padding(.top,prefs.titleTop).padding(.bottom,prefs.titleBottom).opacity(menu ? 1:0.6)}
            Spacer()
            if menu {
                Button{panel = .search}label:{Image(systemName:"magnifyingglass").frame(width:36,height:38)}
                Menu {
                    Button("添加书签",systemImage:"bookmark"){addMark("")}
                    Button("书签与评论",systemImage:"text.bubble"){panel = .marks}
                    Button("正文净化",systemImage:"text.badge.checkmark"){panel = .replace}
                    Button("朗读设置",systemImage:"waveform"){panel = .speech}
                } label:{Image(systemName:"ellipsis.circle").frame(width:36,height:38)}
            }
        }.frame(height:42).padding(.horizontal,15)
    }
    var readerHeader:some View {
        VStack(spacing:0) {
            HStack(spacing:4) {
                info(prefs.headerLeft,alignment:.leading)
                info(prefs.headerCenter,alignment:.center)
                info(prefs.headerRight,alignment:.trailing)
            }
            .padding(.top,prefs.headerTop).padding(.bottom,prefs.headerBottom)
            .padding(.leading,prefs.headerLeftMargin).padding(.trailing,prefs.headerRightMargin)
            if prefs.showHeaderLine {Divider().padding(.horizontal,prefs.headerLeftMargin)}
        }.font(.caption2).foregroundStyle(Color(uiColor:theme.1).opacity(0.7))
    }
    var readerFooter:some View {
        VStack(spacing:0) {
            if prefs.showFooterLine {Divider().padding(.horizontal,prefs.footerLeftMargin)}
            HStack(spacing:4) {
                info(prefs.footerLeft,alignment:.leading)
                info(prefs.footerCenter,alignment:.center)
                info(prefs.footerRight,alignment:.trailing)
            }
            .padding(.top,prefs.footerTop).padding(.bottom,prefs.footerBottom)
            .padding(.leading,prefs.footerLeftMargin).padding(.trailing,prefs.footerRightMargin)
        }.font(.caption2).foregroundStyle(Color(uiColor:theme.1).opacity(0.7))
    }
    @ViewBuilder func info(_ value:Int,alignment:HorizontalAlignment)->some View {
        let pageText="\(page+1) / \(max(1,ranges.count))"
        let percentage="\(Int(100*Double(book.offset)/Double(max(1,text.utf16.count))))%"
        let battery=UIDevice.current.batteryLevel >= 0 ? "🔋 \(Int(UIDevice.current.batteryLevel*100))%":"🔋"
        let content:String = switch value {
        case 1: book.name
        case 2: Date.now.formatted(date:.omitted,time:.shortened)
        case 3: battery
        case 4: pageText
        case 5: percentage
        case 6: pageText+" · "+percentage
        case 7: title
        case 8: Date.now.formatted(date:.omitted,time:.shortened)+" · "+battery
        case 9: Date.now.formatted(date:.omitted,time:.shortened)+" · "+battery
        case 10: battery
        case 11: percentage
        default: ""
        }
        Text(content).lineLimit(1).frame(maxWidth:.infinity,alignment:alignment == .leading ? .leading:alignment == .trailing ? .trailing:.center)
    }
    var footer:some View {
        VStack(spacing:8) {
            HStack{
                Text("第 \(book.index+1) / \(max(1,book.count)) 章")
                Spacer()
                if prefs.turning != 0 {Text("\(page+1) / \(max(1,ranges.count)) 页")}
                else {Text("\(Int(100*Double(book.offset)/Double(max(1,text.utf16.count))))%")}
            }.font(.caption2.monospacedDigit()).opacity(0.65)
            if menu {
                HStack {
                    control("list.bullet","目录"){panel = .contents}
                    Spacer();control("backward.end","上章"){step(-1)}
                    Spacer();control(audio.active ? audio.paused ? "play.fill":"pause.fill":"headphones",audio.active ? audio.paused ? "继续":"暂停":"朗读"){play()}
                    Spacer();control("forward.end","下章"){step(1)}
                    Spacer();control("textformat.size","设置"){panel = .style}
                }
            }
        }.padding(.horizontal,22).frame(height:menu ? 80:26)
    }
    func control(_ icon:String,_ name:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){VStack(spacing:6){Image(systemName:icon).font(.title3).frame(height:22);Text(name).font(.caption)}.frame(minWidth:42)}
    }
    @ViewBuilder var pages:some View {
        Group {
            if prefs.turning==0 {
                PageText(text:rendered,position:book.offset,jump:jump,highlight:highlight,onRead:{position in move(position,scroll:true)},onEnd:step)
            } else if prefs.turning==2 && ranges.indices.contains(page) {
                let r=ranges[page]
                let sub=rendered.attributedSubstring(from:r)
                let marked=highlight?.intersection(r).map{NSRange(location:$0.location-r.location,length:$0.length)}
                PageText(text:sub,position:0,jump:0,highlight:marked,onRead:{_ in},onEnd:{_ in})
                    .background(Color(uiColor:theme.0)).id(page)
                    .transition(.asymmetric(insertion:.move(edge:backwards ? .leading:.trailing),removal:.opacity))
                    .gesture(DragGesture(minimumDistance:30).onEnded{v in turn(v.translation.width<0 ? 1:-1)})
            } else if !ranges.isEmpty {
                PagedText(text:rendered,ranges:ranges,current:page,mode:prefs.turning,mark:highlight,background:theme.0,onPage:{i in if ranges.indices.contains(i){move(ranges[i].location)}}).id(prefs.turning)
            }
        }.contentShape(Rectangle()).simultaneousGesture(SpatialTapGesture().onEnded{value in
            if prefs.turning==0 || (value.location.x>size.width*0.27 && value.location.x<size.width*0.73) {menu.toggle()}
            else {turn(value.location.x<size.width/2 ? -1:1)}
        })
    }
    func turn(_ delta:Int){
        let next=page+delta
        if ranges.indices.contains(next){backwards=delta<0;withAnimation(.easeOut(duration:0.22)){move(ranges[next].location)}}
        else {step(delta)}
    }
    func move(_ offset:Int,scroll:Bool=false){
        book.offset=max(0,min(offset,max(0,text.utf16.count-1)))
        if !scroll {jump+=1}
        saveJob?.cancel();saveJob=Task {try? await Task.sleep(for:.milliseconds(400));if !Task.isCancelled {save()}}
    }
    func save(){guard !loading,error.isEmpty else{return};book.time=now();lib.progress(book)}
    func begin() async {
        AppDelegate.orient(prefs.direction)
        do {
            if prefs.autoSync {do{try await lib.sync(book);book=lib.book(book.id) ?? book}catch{lib.record(error.localizedDescription)}}
            chapters=try lib.chapters(book)
            guard chapters.indices.contains(book.index) else {throw Problem("目录为空")}
            audio.skip={delta in step(delta)}
            audio.onEnd={step(1)}
            load(book.index,offset:book.offset)
        }catch{self.error=error.localizedDescription;loading=false}
    }
    func step(_ delta:Int) {
        guard chapters.indices.contains(book.index+delta) else {if delta>0 {audio.stop()};return}
        let continued=audio.active && !audio.paused
        if continued {audio.pause()}else{audio.stop()}
        load(book.index+delta,continuing:continued)
    }
    func load(_ index:Int,offset:Int=0,continuing:Bool=false) {
        guard chapters.indices.contains(index) else{return}
        if !continuing {audio.stop()}
        request?.cancel();loading=true;error="";images=[:];raw=""
        book.index=index;book.offset=offset
        let chapter=chapters[index]
        request=Task {
            do {
                let value=try await lib.body(book,chapter)
                try Task.checkCancellation()
                raw=value;render();book.offset=min(max(0,text.utf16.count-1),offset)
                jump+=1;loading=false;save()
                if continuing && audio.active {speak(continuing:true)}
                await loadImages()
                if chapters.indices.contains(index+1) && !book.local && !Task.isCancelled {_ = try? await lib.body(book,chapters[index+1])}
            }catch {if !Task.isCancelled {self.error=error.localizedDescription;loading=false;audio.stop()}}
        }
    }
    func render(){
        var t=LocalBooks.filtered(raw,book:book,rules:lib.sources(.replace))
        if prefs.conversion != 0 {t=t.applyingTransform(StringTransform(prefs.conversion==1 ? "Traditional-Simplified":"Simplified-Traditional"),reverse:false) ?? t}
        text=t
        rendered=Style.attributed(t,prefs,images:images,size:size)
        ranges=prefs.turning==0 ? []:Style.ranges(rendered,size:size)
        jump+=1
    }
    func scheduleRender(){
        renderJob?.cancel()
        renderJob=Task {
            do {try await Task.sleep(for:.milliseconds(140))} catch {return}
            guard !Task.isCancelled else{return}
            render()
        }
    }
    func loadImages()async {
        guard let regex=try? NSRegularExpression(pattern:#"\[\[img:(.*?)\]\]"#) else {return}
        let input=text as NSString
        for match in regex.matches(in:text,range:NSRange(location:0,length:input.length)) {
            let key=input.substring(with:match.range(at:1))
            var image:UIImage?
            if book.local && key.hasPrefix("epub:") {
                let directory=Library.root.appendingPathComponent(book.id,isDirectory:true)
                let url=directory.appendingPathComponent(String(key.dropFirst(5)).removingPercentEncoding ?? "").standardizedFileURL
                if url.path.hasPrefix(directory.path+"/"){image=UIImage(contentsOfFile:url.path)}
            } else if let url=URL(string:key),["http","https"].contains(url.scheme ?? ""),let data=try? await URLSession.shared.data(from:url).0 {image=UIImage(data:data)}
            if Task.isCancelled {return}
            if let image {images[key]=image}
        }
        if !images.isEmpty {render()}
    }
    func play(){
        if audio.active {audio.toggle();return}
        guard !loading else{return}
        if let v=voice,!UserDefaults.standard.bool(forKey:v.consentKey) {confirm=true;return}
        speak()
    }
    func speak(continuing:Bool=false) {
        let plain=NSMutableString(string:text)
        if let re=try? NSRegularExpression(pattern:#"\[\[img:.*?\]\]"#) {
            for hit in re.matches(in:text,range:NSRange(location:0,length:plain.length)).reversed() {plain.replaceCharacters(in:hit.range,with:String(repeating:" ",count:hit.range.length))}
        }
        audio.start(plain as String,title:book.name+" · "+title,from:book.offset,config:voice,speed:prefs.speed,minutes:prefs.minutes,continuing:continuing)
    }
    func addMark(_ note:String){
        let sample=(text as NSString).substring(from:min(book.offset,text.utf16.count))
        lib.marks.insert(Mark(bookID:book.id,chapter:book.index,offset:book.offset,label:title+" · "+String(sample.prefix(34)),note:note),at:0)
        lib.persist(lib.marks,"marks");self.note=""
        panel = .marks
    }
    @ViewBuilder func panelView(_ which:Panel)->some View {
        switch which {
        case .style:ReaderSettings(prefs:$lib.prefs,previewTitle:title,previewText:String(text.prefix(1_200)))
        case .replace:ConfigList(kind:.replace)
        case .speech:
            Form {
                Picker("朗读引擎",selection:$lib.prefs.engine){
                    Text("系统语音").tag("")
                    ForEach(lib.sources(.tts)){v in Text(v.name).tag(v.id)}
                }
                Text("选择在线引擎后，正文将分段发送至对应服务。").font(.footnote)
                HStack{Text("语速 \(prefs.speed,specifier:"%.1f")×");Slider(value:$lib.prefs.speed,in:0.5...2,step:0.1)}
                Stepper("定时停止 · \(prefs.minutes==0 ? "关闭":"\(prefs.minutes) 分钟")",value:$lib.prefs.minutes,in:0...180,step:5)
                if audio.active {Button("停止朗读"){audio.stop()}}
                NavigationLink("管理朗读引擎"){ConfigList(kind:.tts)}
            }
        case .contents:
            ScrollViewReader {scroller in
                List(chapters.indices,id:\.self){i in
                    Button(chapters[i].title){panel=nil;load(i)}.foregroundStyle(i==book.index ? Color.jade:Color.primary).id(i)
                }.onAppear{scroller.scrollTo(book.index,anchor:.center)}
            }
        case .marks:
            List {
                Section("本章评论 · 保存在本地"){
                    TextField("在此处写下想法",text:$note,axis:.vertical)
                    Button("添加评论"){addMark(note)}.disabled(note.trimmed.isEmpty)
                    if let c=lib.config(book.source),let url=reviewURL(c){NavigationLink("查看书源评论"){Browser(url:url)}}
                }
                ForEach(lib.marks.filter{$0.bookID==book.id}) {m in
                    markRow(m).swipeActions{Button("删除",role:.destructive){lib.marks.removeAll{$0.id==m.id};lib.persist(lib.marks,"marks")}}
                }
            }
        case .search:
            List {
                TextField("搜索已缓存章节和本地正文",text:$query).submitLabel(.search).onSubmit{find()}
                Button("搜索"){find()}.disabled(query.isEmpty || searching)
                if searching {ProgressView()}
                Text(sheetMessage).font(.caption)
                ForEach(found){m in markRow(m)}
            }
        }
    }
    func reviewURL(_ c:Config)->String? {
        let raw=c.data.obj("ruleReview").str("reviewUrl")
        guard !raw.isEmpty,chapters.indices.contains(book.index) else{return nil}
        return try? BookRuleEngine(source:c).context(book.url,"",1,book,chapters[book.index]).expand(raw,.url).absolute(book.url)
    }
    func markRow(_ m:Mark)->some View {
        Button{panel=nil;load(m.chapter,offset:m.offset)}label:{
            VStack(alignment:.leading){if !m.note.isEmpty {Text(m.note)};Text(m.label).font(.subheadline).foregroundStyle(.secondary)}
        }
    }
    func find(){
        guard !query.isEmpty else{return}
        searching=true;found=[];sheetMessage=""
        Task {
            var count=0
            for (i,ch) in chapters.enumerated() {
                guard let content=try? lib.store.cached(book,ch.url) else {continue}
                count+=1
                let ns=content as NSString
                var start=0
                while start<ns.length && found.count<500 {
                    let hit=ns.range(of:query,options:.caseInsensitive,range:NSRange(location:start,length:ns.length-start))
                    if hit.location==NSNotFound {break}
                    found.append(Mark(bookID:book.id,chapter:i,offset:hit.location,label:ch.title+" · "+String(ns.substring(from:hit.location).prefix(45))))
                    start=NSMaxRange(hit)
                }
                if found.count>=500 {break}
                if i%20==0 {await Task.yield()}
            }
            sheetMessage="已查找 \(count) 章，显示 \(found.count) 条结果";searching=false
        }
    }
}

