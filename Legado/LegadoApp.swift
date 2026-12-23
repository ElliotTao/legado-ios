import SwiftUI
import UniformTypeIdentifiers

extension Color {
    static let jade=Color(red:0.09,green:0.49,blue:0.43)
}
@main struct LegadoApp:App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    private let library=Result {try Library.open()}
    var body:some Scene {
        WindowGroup {
            switch library {
            case .success(let lib):RootView(lib:lib).environmentObject(lib).tint(.jade)
            case .failure(let error):ContentUnavailableView("资料库无法打开",systemImage:"externaldrive.badge.exclamationmark",description:Text(error.localizedDescription))
            }
        }
    }
}
final class AppDelegate:NSObject,UIApplicationDelegate {
    static var mask:UIInterfaceOrientationMask = .all
    func application(_ application:UIApplication,supportedInterfaceOrientationsFor window:UIWindow?)->UIInterfaceOrientationMask {Self.mask}
    static func orient(_ value:Int) {
        mask=value==1 ? .portrait:value==2 ? .landscape:.all
        guard let scene=UIApplication.shared.connectedScenes.first as? UIWindowScene else {return}
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations:mask))
    }
}
struct RootView:View {
    @ObservedObject var lib:Library
    @Environment(\.scenePhase) var phase
    @State private var ask:Kind?
    @State private var remote=""
    var body:some View {
        TabView(selection:$lib.tab) {
            NavigationStack { ShelfView() }.tabItem{Label("书架",systemImage:"books.vertical.fill")}.tag(0)
            NavigationStack { Discovery() }.tabItem{Label("发现",systemImage:"safari.fill")}.tag(1)
            NavigationStack { Feeds() }.tabItem{Label("订阅",systemImage:"dot.radiowaves.left.and.right")}.tag(2)
            NavigationStack { SettingsHome() }.tabItem{Label("我的",systemImage:"person.crop.circle.fill")}.tag(3)
        }
        .preferredColorScheme(lib.prefs.appearance==0 ? nil:lib.prefs.appearance==1 ? .light:.dark)
        .onChange(of:lib.prefs){lib.savePrefs()}
        .onChange(of:phase){if phase != .active {lib.savePrefs(immediate:true)}}
        .onDisappear {lib.savePrefs(immediate:true)}
        .onOpenURL { url in
            if url.isFileURL {lib.perform("导入中"){try await lib.importFile(url)};return}
            guard url.scheme=="legado",url.host=="import",let kind=Kind.allCases.first(where:{$0.rawValue.lowercased()==url.lastPathComponent.lowercased()}),let src=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name=="src"})?.value else {lib.message="无法识别导入链接";return}
            remote=src;ask=kind
        }
        .confirmationDialog("从 \(URL(string:remote)?.host ?? "链接") 导入配置？",isPresented:Binding(get:{ask != nil},set:{if !$0 {ask=nil}}),titleVisibility:.visible,presenting:ask) {k in
            Button("获取\(k.title)"){lib.perform("获取中"){try await lib.importText(remote,kind:k)}}
        }
        .sheet(item:$lib.pending){ batch in ImportPreview(batch:batch) }
        .fullScreenCover(item:$lib.reading){book in ReaderView(book:book)}
        .overlay {if let label=lib.busy {ProgressView(label).padding(24).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))}}
        .alert("阅读",isPresented:Binding(get:{lib.message != nil},set:{if !$0 {lib.message=nil}})) {Button("好"){lib.message=nil}} message:{Text(lib.message ?? "")}
    }
}

struct ImportPreview:View {
    @EnvironmentObject var lib:Library
    @Environment(\.dismiss) var dismiss
    let batch:ImportBatch
    @State private var error=""
    var body:some View {
        NavigationStack {
            List {
                if let snap=batch.snapshot {Text("含 \(snap.shelf.count) 本书、\(snap.marks.count) 条书签与批注及阅读设置")}
                if !batch.progress.isEmpty {Text("匹配本地书架的 \(batch.progress.count) 条进度")}
                Section("共 \(batch.entries.count) 项，重复项按标识合并") {
                    ForEach(Array(batch.entries.enumerated()),id:\.offset){_,entry in
                        HStack{Label(entry.name,systemImage:entry.kind.icon);Spacer();Text(lib.config(entry.id)==nil ? "新增":"更新").foregroundStyle(.secondary)}
                    }
                }
                Text("部分规则会执行 JavaScript 或向网站发送请求。仅导入可信来源。").font(.footnote).foregroundStyle(.secondary)
                if !error.isEmpty {Text(error).foregroundStyle(.red)}
            }.navigationTitle("导入预览").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("导入"){do {try lib.apply(batch);dismiss()} catch {self.error=error.localizedDescription}}}
            }
        }
        .onDisappear{if let dir=batch.directory {try? FileManager.default.removeItem(at:dir)}}
    }
}
struct ShareSheet:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController {UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ view:UIActivityViewController,context:Context){}
}
struct ExportFile:Identifiable {let url:URL;var id:URL {url}}
struct ImportMenu:View {
    @EnvironmentObject var lib:Library
    var kind:Kind?=nil
    var showLabel=false
    @State private var file=false; @State private var link=false; @State private var text=""
    var body:some View {
        Menu {
            Button("从文件导入",systemImage:"folder"){file=true}
            Button("从剪贴板导入",systemImage:"doc.on.clipboard"){let value=UIPasteboard.general.string ?? "";lib.perform("导入中"){try await lib.importText(value,kind:kind)}}
            Button("从网址导入",systemImage:"link"){link=true}
        } label:{if showLabel {Label("导入",systemImage:"square.and.arrow.down")} else {Image(systemName:"square.and.arrow.down")}}
        .fileImporter(isPresented:$file,allowedContentTypes:[.item]){result in
            lib.perform("导入中"){try await lib.importFile(result.get(),kind:kind)}
        }
        .alert("输入配置网址",isPresented:$link) {
            TextField("https://",text:$text).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("取消",role:.cancel){}
            Button("导入"){lib.perform("下载中"){try await lib.importText(text,kind:kind)}}
        }
    }
}

