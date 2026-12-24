import SwiftUI

struct HeaderRow:Identifiable {
    let id=UUID()
    var name="",value=""
}
struct VoiceEditor:View {
    @EnvironmentObject var lib:Library
    @Environment(\.dismiss) var dismiss
    @StateObject private var player=Narration()
    @State private var voice:VoiceConfig
    @State private var secret:String
    @State private var rows=[HeaderRow]()
    @State private var useRows=false
    @State private var sample="你好，欢迎使用阅读。风吹过树梢，书页轻轻翻动。"
    @State private var result=""
    @State private var alert=false
    @State private var error=""
    @State private var speed=1.0
    let initial:VoiceConfig
    init(config:Config){
        let v=VoiceConfig(config)
        initial=v;_voice=State(initialValue:v);_secret=State(initialValue:Vault.read(v.account))
    }
    var body:some View {
        Form {
            Section("服务") {
                TextField("引擎名称",text:$voice.name)
                Picker("请求方式",selection:$voice.method){Text("GET").tag("GET");Text("POST").tag("POST")}.pickerStyle(.segmented)
                TextField("https://",text:$voice.url,axis:.vertical).keyboardType(.URL)
                SecureField("API Key · 仅保存在钥匙串",text:$secret)
            }
            Section {
                TextField("音色 ID（可选）",text:$voice.voice)
                TextField("模型（可选）",text:$voice.model)
                CodeInput(label:"自定义变量 · JSON",value:$voice.variables,height:45)
            } header:{Text("参数")} footer:{Text("模板变量\n{{speakText}}  {{speakSpeed}}  {{speed}}\n{{voiceId}}  {{apiKey}}  {{model}}").textSelection(.enabled)}
            headerSection
            Section("请求参数") {
                CodeInput(label:"Query · JSON",value:$voice.query,height:48)
                if voice.method=="POST" {
                    Picker("Body 类型",selection:$voice.format){ForEach(["JSON","表单","文本"],id:\.self){Text($0)}}
                    CodeInput(label:"Body / Data",value:$voice.body,height:160)
                }
            }
            Section("响应"){
                Picker("音频来源",selection:$voice.response){ForEach(["直接音频","JSON 链接","JSON Base64"],id:\.self){Text($0)}}
                if voice.response != "直接音频" {TextField("JSONPath，例如 $.data.url",text:$voice.path)}
            }
            Section("播放与网络"){
                Stepper("请求超时 \(voice.timeout) 秒",value:$voice.timeout,in:5...120,step:5)
                Stepper("最大并发 \(voice.concurrency)",value:$voice.concurrency,in:1...4)
                Stepper("每段最多 \(voice.length) 字",value:$voice.length,in:20...2000,step:20)
                HStack{Text("语速 \(speed,specifier:"%.1f")×");Slider(value:$speed,in:0.5...2,step:0.1)}
            }
            Section("调试"){
                TextField("试听文本",text:$sample,axis:.vertical)
                Button("预览请求"){do {result=try prepared().0.preview(sample,speed:speed)} catch {self.error=error.localizedDescription}}
                Button(player.active ? "停止试听":"试听"){if player.active {player.stop()} else {alert=true}}
                if !player.status.isEmpty {Text(player.status).font(.caption)}
                if let message=player.error {Text(message).foregroundStyle(.red)}
                if !result.isEmpty {Text(result).font(.caption.monospaced()).textSelection(.enabled)}
            }
        }.autocorrectionDisabled().textInputAutocapitalization(.never)
        .navigationTitle("在线朗读").navigationBarTitleDisplayMode(.inline)
        .toolbar{
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
            ToolbarItem(placement:.confirmationAction){Button("保存"){save()}}
        }
        .alert("发送试听文本至当前接口？",isPresented:$alert){
            Button("取消",role:.cancel){}
            Button("试听"){
                do {let (v,k)=try prepared();player.start(sample,title:"试听",config:v,speed:speed,key:k)}
                catch {self.error=error.localizedDescription}
            }
        }message:{Text("服务商可能对合成音频收费。")}
        .alert("配置错误",isPresented:Binding(get:{!error.isEmpty},set:{if !$0 {error=""}})){Button("好"){}}message:{Text(error)}
        .onAppear{speed=lib.prefs.speed}
        .onDisappear{player.stop()}
    }
    var headerSection:some View {
        Section("Headers"){
            Toggle("键值编辑",isOn:Binding(get:{useRows},set:{value in
                do {
                    if value {rows=try voice.dict(voice.headers,"Headers").sorted{$0.key<$1.key}.map{HeaderRow(name:$0.key,value:string($0.value))}}
                    else {voice.headers=try rowJSON()}
                    useRows=value
                }catch{self.error=error.localizedDescription}
            }))
            if useRows {
                ForEach($rows){$row in
                    VStack{
                        TextField("名称",text:$row.name)
                        TextField("值",text:$row.value,axis:.vertical)
                    }
                }.onDelete{rows.remove(atOffsets:$0)}
                Button("新增请求头"){rows.append(HeaderRow())}
            } else {CodeInput(label:"JSON",value:$voice.headers,height:105)}
            Text("密钥请使用 {{apiKey}}，避免将其他私密信息直接写进模板。").font(.caption).foregroundStyle(.secondary)
        }
    }
    func rowJSON()throws->String {
        var fields=Object()
        for row in rows where !row.name.trimmed.isEmpty {fields[row.name.trimmed]=row.value}
        return try json(fields,pretty:true)
    }
    func prepared()throws->(VoiceConfig,String) {
        var v=voice
        v.name=v.name.trimmed;v.url=v.url.trimmed;v.voice=v.voice.trimmed;v.model=v.model.trimmed
        if useRows {v.headers=try rowJSON()}
        let k=v.extractSecret().or(secret.trimmed).trimmed
        _=try v.config();_=try v.request(sample,speed:speed,key:"REDACTED")
        return (v,k)
    }
    func save() {
        do {
            let (v,k)=try prepared()
            guard !v.name.trimmed.isEmpty else {throw Problem("请填写引擎名称")}
            try Vault.set(k,for:v.account)
            try lib.upsert(v.config(),replacing:initial.id)
            if v.account != initial.account {try? Vault.set("",for:initial.account)}
            lib.prefs.speed=speed;dismiss()
        }catch {self.error=error.localizedDescription}
    }
}

