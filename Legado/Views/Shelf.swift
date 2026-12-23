import SwiftUI

struct Cover:View {
    let book:Book
    var width:CGFloat=60
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color.jade,Color(red:0.03,green:0.24,blue:0.25)],startPoint:.topLeading,endPoint:.bottomTrailing)
            VStack(spacing:8) {
                Text(book.name).font(.system(size:width*0.17,weight:.medium,design:.serif)).lineLimit(4)
                Image(systemName:"book.closed").font(.footnote)
            }.padding(5).foregroundStyle(.white)
            if book.cover.hasPrefix("epub:"),let img=UIImage(contentsOfFile:Library.root.appendingPathComponent(book.id).appendingPathComponent(String(book.cover.dropFirst(5)).removingPercentEncoding ?? "").path) {
                Image(uiImage:img).resizable().scaledToFill()
            } else if book.cover.hasPrefix("http") {
                AsyncImage(url:URL(string:book.cover)){img in img.resizable().scaledToFill()}placeholder:{EmptyView()}
            }
        }.frame(width:width,height:width*1.42).clipShape(RoundedRectangle(cornerRadius:6)).shadow(color:.black.opacity(0.13),radius:4,y:2)
    }
}
struct BookRow:View {
    let book:Book
    var body:some View {
        HStack(spacing:15) {
            Cover(book:book)
            VStack(alignment:.leading,spacing:7) {
                Text(book.name).font(.headline).foregroundStyle(.primary).lineLimit(2)
                Text(book.author.or(book.local ? "本地书籍":"未知作者")).font(.subheadline).foregroundStyle(.secondary)
                Text(book.last.or(book.summary)).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if book.unread>0 {Text("\(book.unread)").font(.caption.bold()).foregroundStyle(Color.jade)}
        }.padding(.vertical,5).contentShape(Rectangle())
    }
}
struct ShelfView:View {
    @EnvironmentObject var lib:Library
    @State private var query=""
    @State private var group=""
    @State private var grouping=false
    @State private var newGroup=""
    @State private var editing=false
    @State private var selected=Set<String>()
    @State private var confirm=false
    @State private var file=false
    @State private var target:Book?
    @State private var alt:Book?
    var books:[Book] {
        lib.books.filter{(group.isEmpty || $0.group==group) && (query.isEmpty || ($0.name+$0.author).localizedCaseInsensitiveContains(query))}.sorted {a,b in
            switch lib.prefs.sort {case 1:return a.name.localizedStandardCompare(b.name) == .orderedAscending;case 2:return a.unread>b.unread;default:return max(a.time,a.added)>max(b.time,b.added)}
        }
    }
    var body:some View {
        ScrollView {
            if lib.books.isEmpty {empty}
            else {
                HStack {
                    Menu {
                        Button("全部书籍"){group=""}
                        ForEach(Set(lib.books.map(\.group)).sorted().filter{!$0.isEmpty},id:\.self){g in Button(g){group=g}}
                    } label:{Label(group.or("全部书籍"),systemImage:"folder").font(.subheadline.weight(.medium))}
                    Spacer();Text("\(books.count) 本").font(.subheadline).foregroundStyle(.secondary)
                }.padding(.horizontal,20).padding(.vertical,10)
                if books.isEmpty {ContentUnavailableView.search(text:query)}
                LazyVGrid(columns:lib.prefs.grid ? [GridItem(.adaptive(minimum:100),spacing:14)]:[GridItem(.flexible())],alignment:.leading,spacing:18) {
                    ForEach(books){ book in cell(book) }
                }.padding(.horizontal,18)
            }
        }
        .refreshable {await refresh()}
        .navigationTitle(editing ? "已选 \(selected.count) 本":"书架")
        .searchable(text:$query,prompt:"书名或作者")
        .toolbar {
            if editing {
                ToolbarItem(placement:.topBarLeading){Button("全选"){selected=Set(books.map(\.id))}}
                ToolbarItem(placement:.primaryAction){Button("完成"){finish()}}
            } else {
                ToolbarItemGroup(placement:.topBarTrailing) {
                    ImportMenu()
                    Menu {
                        Button("导入本地书籍",systemImage:"doc.badge.plus"){file=true}
                        Button("检查更新",systemImage:"arrow.clockwise"){Task{await refresh()}}
                        Button(lib.prefs.grid ? "列表视图":"网格视图",systemImage:lib.prefs.grid ? "list.bullet":"square.grid.3x3"){lib.prefs.grid.toggle()}
                        Picker("排序",selection:$lib.prefs.sort){Text("最近阅读").tag(0);Text("书名").tag(1);Text("未读数量").tag(2)}
                        Button("批量管理",systemImage:"checklist"){editing=true}
                    } label:{Image(systemName:"ellipsis.circle")}
                }
            }
        }
        .safeAreaInset(edge:.bottom){if editing {
            HStack {Button("移至分组"){newGroup="";grouping=true};Spacer();Button("删除",role:.destructive){confirm=true}}.disabled(selected.isEmpty).padding().background(.bar)
        }}
        .confirmationDialog("删除选中的书籍和本地内容？",isPresented:$confirm,titleVisibility:.visible){
            Button("删除 \(selected.count) 本",role:.destructive){let ids=selected;lib.perform{try lib.remove(ids)};finish()}
        }
        .alert("移动到分组",isPresented:$grouping){
            TextField("留空取消分组",text:$newGroup)
            Button("取消",role:.cancel){}
            Button("确定"){
                for i in lib.books.indices where selected.contains(lib.books[i].id) {lib.books[i].group=newGroup.trimmed}
                lib.persist(lib.books,"books");finish();group=""
            }
        }
        .fileImporter(isPresented:$file,allowedContentTypes:[.plainText,.init(filenameExtension:"epub") ?? .item]){result in lib.perform("解析书籍"){try await lib.importFile(result.get())}}
        .navigationDestination(item:$target){b in Details(book:b)}
        .navigationDestination(item:$alt){b in Discovery(replacing:b)}
    }
    private var empty:some View {
        VStack(spacing:18) {
            Image(systemName:"books.vertical.fill").font(.system(size:56,weight:.light)).foregroundStyle(Color.jade).padding(26).background(Color.jade.opacity(0.09),in:Circle())
            Text("把第一本书放上书架").font(.title3.bold())
            Text("导入 TXT 或 EPUB，也可以添加书源\n搜索你想读的书。").multilineTextAlignment(.center).foregroundStyle(.secondary).font(.subheadline).lineSpacing(4)
            Button {file=true} label:{Label("导入本地书籍",systemImage:"plus").font(.headline).padding(.horizontal,20).padding(.vertical,6)}.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            NavigationLink("管理书源"){ConfigList(kind:.source)}.font(.subheadline)
        }.frame(maxWidth:.infinity).padding(.top,80)
    }
    func cell(_ b:Book)->some View {
        Button {
            if editing {if selected.contains(b.id) {selected.remove(b.id)} else {selected.insert(b.id)}}
            else {lib.reading=b}
        } label:{
            Group {
                if lib.prefs.grid {
                    VStack(alignment:.leading,spacing:8) {
                        Cover(book:b,width:100).overlay(alignment:.topTrailing){
                            if b.unread>0 {Text("\(b.unread)").font(.caption2.bold()).padding(5).foregroundStyle(.white).background(Color.jade,in:Capsule()).padding(4)}
                        }
                        Text(b.name).font(.subheadline.weight(.medium)).lineLimit(1).frame(width:100,alignment:.leading)
                        Text(b.time==0 ? "未开始":"读至 \(b.index+1) / \(b.count)").font(.caption).foregroundStyle(.secondary)
                    }
                } else {BookRow(book:b)}
            }.overlay(alignment:.topLeading){if editing {Image(systemName:selected.contains(b.id) ? "checkmark.circle.fill":"circle").foregroundStyle(Color.jade).background(.white,in:Circle()).font(.title2)}}
        }.buttonStyle(.plain).contextMenu {
            Button("详情与目录",systemImage:"list.bullet"){target=b}
            if !b.local {
                Button("换源",systemImage:"arrow.triangle.2.circlepath"){alt=b}
                Button("缓存全书",systemImage:"arrow.down.circle"){cache(b)}
                Button("检查更新",systemImage:"arrow.clockwise"){lib.perform("检查更新"){try await lib.refresh(b)}}
            }
            Button("分组",systemImage:"folder"){selected=[b.id];newGroup=b.group;grouping=true}
            Button("删除",systemImage:"trash",role:.destructive){selected=[b.id];confirm=true}
        }
    }
    func finish(){editing=false;selected=[]}
    func cache(_ b:Book) {
        lib.perform("缓存中"){
            let chapters=try lib.chapters(b)
            for (i,c) in chapters.enumerated() {
                guard lib.book(b.id) != nil else {break}
                lib.busy="缓存 \(i+1)/\(chapters.count)"
                _=try await lib.body(b,c)
            }
        }
    }
    func refresh()async {
        var failures=[String]()
        for b in books where !b.local {do {try await lib.refresh(b)} catch {failures.append(b.name+" · "+error.localizedDescription)}}
        if !failures.isEmpty {lib.message=failures.joined(separator:"\n")}
    }
}

