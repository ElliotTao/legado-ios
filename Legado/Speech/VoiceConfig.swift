import Foundation

struct VoiceConfig:Identifiable {
    var original:Config
    var id:String {original.id}
    var name="",url="",method="GET",headers="{}",query="{}",body="",format="JSON"
    var response="直接音频",path="$.data.url",voice="",model="",variables="{}"
    var timeout=30,concurrency=2,length=160
    var account:String {"tts:\(id):\(url)"}
    var consentKey:String {"consent:\(id):\(url)"}
    init(_ config:Config=Config(.tts)) {
        original=config
        let d=config.data
        name=d.str("name")
        let parts=d.str("url").requestParts
        url=parts.0
        let opts=object(parts.1)
        method=opts.str("method","GET").uppercased()
        let merged=d.obj("header").merging(opts.obj("headers")){_,b in b}
        headers=(try? json(merged,pretty:true)) ?? "{}"
        body=opts.str("body")
        let ext=d.obj("ios")
        format=ext.str("format",body.trimmed.hasPrefix("{") || body.trimmed.hasPrefix("[") ? "JSON":body.contains("=") ? "表单":"文本")
        query=ext.str("query","{}");path=ext.str("path",path);response=ext.str("response",response)
        model=ext.str("model");voice=ext.str("voice");variables=ext.str("variables","{}")
        timeout=min(120,max(5,Int(ext.str("timeout")) ?? 30))
        concurrency=min(4,max(1,Int(ext.str("concurrency")) ?? Int(d.str("concurrentRate")) ?? 2))
        length=min(2000,max(20,Int(ext.str("length")) ?? 160))
    }
    static var fish:Self {
        var v=Self()
        v.name="Fish Audio";v.url="https://api.fish.audio/v1/tts";v.method="POST";v.model="s3-pro";v.format="JSON"
        v.headers=#"""
        {
          "Authorization": "Bearer {{apiKey}}",
          "Content-Type": "application/json",
          "model": "{{model}}"
        }
        """#
        v.body=#"""
        {
          "text": "{{speakText}}",
          "reference_id": "{{voiceId}}",
          "format": "mp3",
          "prosody": { "speed": {{speed}} }
        }
        """#
        return v
    }
    mutating func extractSecret()->String {
        var map=object(headers)
        var key=original.data.str("apiKey")
        original.data.removeValue(forKey:"apiKey")
        for (field,value) in map where ["authorization","x-api-key","api-key","apikey"].contains(field.lowercased()) {
            let raw=string(value)
            guard !raw.contains("{{"),!raw.isEmpty else {continue}
            let bearer=raw.lowercased().hasPrefix("bearer ")
            key=bearer ? String(raw.dropFirst(7)):raw
            map[field]=(bearer ? "Bearer ":"")+"{{apiKey}}"
        }
        headers=(try? json(map,pretty:true)) ?? "{}"
        return key
    }
    func dict(_ text:String,_ name:String)throws->Object {
        guard let result=try? parse(text.trimmed.or("{}")) as? Object else {throw Problem("\(name) 需要 JSON 对象")}
        return result
    }
    func config() throws ->Config {
        var d=original.data
        let header=try dict(headers,"Headers")
        _=try dict(query,"Query");_=try dict(variables,"变量")
        var opts=object(d.str("url").requestParts.1)
        opts.removeValue(forKey:"headers")
        opts["method"]=method
        if method=="POST" {opts["body"]=body} else {opts.removeValue(forKey:"body")}
        d["url"]=try url+","+json(opts)
        d["header"]=try json(header)
        d["name"]=name
        d["ios"]=["format":format,"response":response,"path":path,"voice":voice,"model":model,"variables":variables,"query":query,"timeout":timeout,"concurrency":concurrency,"length":length] as Object
        let config=Config(.tts,d)
        try config.validate()
        return config
    }
    func request(_ text:String,speed:Double,key:String)throws ->URLRequest {
        var vars=try dict(variables,"变量")
        let rate=min(2,max(0.5,speed))
        vars.merge(["speakText":text,"speakSpeed":min(50,max(5,Int((speed*10).rounded()))),"speed":rate,"voiceId":voice,"model":model,"apiKey":key] as Object){_,b in b}
        let script=Script(vars:vars,library:original.data.str("jsLib"))
        if original.data.str("loginUrl").contains("JavaImporter") {throw Problem("此朗读规则使用不支持的 Android JavaImporter 登录脚本")}
        var target=try script.expand(url,.url)
        let params=try dict(query,"Query")
        for name in params.keys.sorted() {
            target += target.contains("?") ? "&":"?"
            target += name.encoded + "=" + (try script.expand(params.str(name))).encoded
        }
        guard let endpoint=URL(string:target),let scheme=endpoint.scheme,["http","https"].contains(scheme),endpoint.host != nil else {throw Problem("请检查朗读接口地址")}
        var req=URLRequest(url:endpoint,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:TimeInterval(timeout))
        req.httpMethod=method
        req.httpShouldHandleCookies=original.data.flag("enabledCookieJar",false)
        for (field,value) in try dict(headers,"Headers") {
            let expanded=try script.expand(string(value))
            guard !expanded.contains("\r"),!expanded.contains("\n") else {throw Problem("请求头不能含有换行符")}
            req.setValue(expanded,forHTTPHeaderField:field)
        }
        if method=="POST" {
            var content:String
            let type:String
            switch format {
            case "JSON":
                let expanded=try script.expand(body,.json)
                guard var payload=try? parse(expanded) else {throw Problem("Body 不是有效 JSON，请检查引号和变量")}
                if voice.isEmpty,var obj=payload as? Object,obj.str("reference_id").isEmpty {obj.removeValue(forKey:"reference_id");payload=obj}
                content=try json(payload);type="application/json"
            case "表单":
                if body.trimmed.hasPrefix("{") {
                    let fields=try dict(body,"表单")
                    content=try fields.keys.sorted().map{ k in k.encoded+"="+(try script.expand(fields.str(k))).encoded }.joined(separator:"&")
                } else {content=try script.expand(body,.url)}
                type="application/x-www-form-urlencoded"
            default:content=try script.expand(body);type="text/plain; charset=utf-8"
            }
            if req.value(forHTTPHeaderField:"Content-Type")==nil {req.setValue(type,forHTTPHeaderField:"Content-Type")}
            req.httpBody=Data(content.utf8)
        }
        return req
    }
    func preview(_ text:String,speed:Double)throws->String {
        let req=try request(text,speed:speed,key:"••••")
        let lines=(req.allHTTPHeaderFields ?? [:]).map { k,v in
            k+": "+(["content-type","model","accept"].contains(k.lowercased()) ? v:"••••")
        }.sorted()
        return ([method+" "+(req.url?.absoluteString ?? "")]+lines+["",String(decoding:req.httpBody ?? Data(),as:UTF8.self)]).joined(separator:"\n")
    }
    func audio(_ text:String,speed:Double,key:String,client:NetworkClient)async throws->Data {
        if key.isEmpty && [url,headers,query,body].contains(where:{$0.contains("{{apiKey}}")}) {throw Problem("请先填写 API Key")}
        let req=try request(text,speed:speed,key:key)
        let (bytes,http)=try await client.send(req)
        let result:Data
        switch response {
        case "JSON 链接","JSON Base64":
            let root=try JSONSerialization.jsonObject(with:bytes)
            guard let field=try JSONPath.select(path,in:root).first as? String,!field.isEmpty else {throw Problem("未提取到音频，请检查 JSONPath \(path)")}
            if response=="JSON 链接" {
                guard let link=URL(string:field,relativeTo:http.url)?.absoluteURL else {throw Problem("音频地址不正确")}
                result=try await client.send(URLRequest(url:link,timeoutInterval:TimeInterval(timeout))).0
            } else {
                guard let data=Data(base64Encoded:field.components(separatedBy:",").last ?? "",options:.ignoreUnknownCharacters) else {throw Problem("Base64 音频无效")}
                result=data
            }
        default:
            if http.mimeType=="application/json" || http.mimeType=="text/html" {throw Problem("接口返回了 \(http.mimeType ?? "")，请检查鉴权和响应类型")}
            result=bytes
        }
        guard !result.isEmpty else {throw Problem("接口返回的音频为空")}
        return result
    }
}

