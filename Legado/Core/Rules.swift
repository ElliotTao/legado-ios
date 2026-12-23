import Foundation
import JavaScriptCore
import SwiftSoup
import Fuzi

enum JSONPath {
    static func select(_ path:String, in data:Any) throws -> [Any] {
        var nodes=[data]
        let keys=path.replace(#"\[['"]([^'"]+)['"]\]"#,with:".$1").replace(#"\[(-?\d+|\*)\]"#,with:".$1")
            .replacingOccurrences(of:"..",with:".~")
        func descend(_ value:Any,_ key:String)->[Any] {
            if let map=value as? Object {
                return (map[key].map{[$0]} ?? []) + map.values.flatMap{descend($0,key)}
            }
            return (value as? [Any] ?? []).flatMap{descend($0,key)}
        }
        for part in keys.split(separator:".").map(String.init) where part != "$" && part != "@" {
            if part.contains("[") {throw Problem("不支持的 JSONPath 表达式 \(part)")}
            nodes=nodes.flatMap { node -> [Any] in
                if part.hasPrefix("~") {return descend(node,String(part.dropFirst()))}
                if let list=node as? [Any] {
                    if part=="*" {return list}
                    if let index=Int(part) {
                        let i=index<0 ? list.count+index:index
                        return list.indices.contains(i) ? [list[i]]:[]
                    }
                    return list.compactMap{ ($0 as? Object)?[part] }
                }
                if let map=node as? Object {
                    if part=="*" {return Array(map.values)}
                    if let value=map[part] {return [value]}
                }
                return []
            }
        }
        return nodes
    }
}

struct Script {
    var vars:Object=[:]
    var library=""
    func eval(_ code:String, result:Any="")throws -> Any {
        if let value=vars[code.trimmed] { return value }
        guard let js=JSContext() else {throw Problem("无法启动 JavaScriptCore")}
        var error:String?
        js.exceptionHandler={_,value in error=value?.toString()}
        for (key,value) in vars {js.setObject(value,forKeyedSubscript:key as NSString)}
        js.setObject(result,forKeyedSubscript:"result" as NSString)
        js.evaluateScript("""
        var java = {
          encodeURI: function(x){return encodeURIComponent(x).replace(/%20/g,'+')},
          decodeURI: function(x){return decodeURIComponent(x.replace(/\\+/g,' '))},
          getTimeStamp: function(){return Date.now()},
          getString: function(k){return String(result[k] || '')},
          log: function(x){return x}
        };
        java = new Proxy(java,{get:function(o,k){if(k in o)return o[k];throw new Error("不支持的 Android API java."+k)}});
        """)
        if !library.isEmpty {js.evaluateScript(library)}
        let value=js.evaluateScript(code)
        if let error {
            let prefix=["Packages","JavaImporter","java.","importClass","android"].contains(where:error.contains) ? "此规则使用了不支持的 Android / Rhino API":"JavaScript 规则错误"
            throw Problem(prefix + " · " + error)
        }
        if value?.isUndefined != false || value?.isNull == true {return ""}
        return value?.toObject() ?? ""
    }
    enum Context {case plain, url, json}
    func expand(_ input:String,_ context:Context = .plain)throws ->String {
        let regex=try NSRegularExpression(pattern:#"\{\{([\s\S]*?)\}\}"#)
        let ns=input as NSString
        var output=input
        for match in regex.matches(in:input,range:NSRange(location:0,length:ns.length)).reversed() {
            let expr=ns.substring(with:match.range(at:1)).trimmed
            let value=try eval(expr)
            var text=string(value)
            switch context {
            case .url:
                if !expr.contains("encodeURI") {text=text.encoded}
            case .json:
                var quoted=false, escaped=false
                for c in ns.substring(to:match.range.location) {
                    if escaped {escaped=false; continue}
                    if c=="\\" {escaped=true} else if c=="\"" {quoted.toggle()}
                }
                if quoted {text=String(try json(text).dropFirst().dropLast())}
                else {text=try json(value)}
            case .plain:break
            }
            output=(output as NSString).replacingCharacters(in:match.range,with:text)
        }
        return output
    }
}

struct Rule {
    var script=Script()
    func value(_ rule:String,_ input:String)throws ->String {
        try list(rule,input).joined(separator:"\n").trimmed
    }
    func list(_ raw:String,_ input:String,nodes:Bool=false)throws ->[String] {
        var rule=raw.trimmed
        if rule.isEmpty {return []}
        if rule.hasPrefix("@js:") {return try self.jsList(String(rule.dropFirst(4)),input)}
        if let start=rule.range(of:"<js>"),let end=rule.range(of:"</js>",range:start.upperBound..<rule.endIndex) {
            let before=String(rule[..<start.lowerBound])
            let result=try jsList(String(rule[start.upperBound..<end.lowerBound]),before.isEmpty ? input:value(before,input))
            let rest=String(rule[end.upperBound...])
            return rest.isEmpty ? result:try list(rest,result.joined(separator:"\n"),nodes:nodes)
        }
        if let r=rule.range(of:"@js:") {
            return try jsList(String(rule[r.upperBound...]),value(String(rule[..<r.lowerBound]),input))
        }
        if rule.contains("{{") {rule=try script.expand(rule)}
        let parts=rule.components(separatedBy:"##")
        rule=parts[0]
        var values:[String]=[]
        if rule.contains("||") || rule.contains("&&") || rule.contains("%%") {
            let op=rule.contains("||") ? "||":rule.contains("&&") ? "&&":"%%"
            var groups=[[String]]()
            for item in rule.components(separatedBy:op) {
                let result=try list(item,input,nodes:nodes).filter{!$0.isEmpty}
                groups.append(result)
                if op=="||" && !result.isEmpty {break}
            }
            if op=="%%" {
                for i in 0..<(groups.map(\.count).max() ?? 0) { for g in groups where g.indices.contains(i) {values.append(g[i])} }
            } else {values=groups.flatMap{$0}}
        } else if rule.hasPrefix("$") || rule.lowercased().hasPrefix("@json:") {
            let path=rule.hasPrefix("$") ? rule:String(rule.dropFirst(6))
            values=try JSONPath.select(path,in:parse(input)).flatMap { value -> [String] in
                if let array=value as? [Any] {return array.map{string($0)}}
                return [string(value)]
            }
        } else if rule.hasPrefix("/") || rule.lowercased().hasPrefix("@xpath:") {
            let path=rule.hasPrefix("/") ? rule:String(rule.dropFirst(7))
            let doc=try HTMLDocument(string:input)
            values=doc.xpath(path).map{nodes ? $0.rawXML:$0.stringValue}
        } else if rule.hasPrefix(":") || rule.hasPrefix("@regex:") {
            let re=try NSRegularExpression(pattern:String(rule.dropFirst(rule.hasPrefix(":") ? 1:7)))
            values=re.matches(in:input,range:NSRange(input.startIndex...,in:input)).compactMap { match in
                let r=match.range(at:match.numberOfRanges>1 ? 1:0)
                return r.location==NSNotFound ? nil:(input as NSString).substring(with:r)
            }
        } else if rule.isEmpty || rule=="result" {values=[input]}
        else if rule.hasPrefix("http") {values=[rule]}
        else {values=try css(rule,input,nodes)}
        if parts.count>=2 {
            let regex=try NSRegularExpression(pattern:parts[1])
            values=values.map{ v in
                let r=NSRange(v.startIndex...,in:v)
                let range=parts.count>3 ? regex.firstMatch(in:v,range:r)?.range ?? r:r
                return regex.stringByReplacingMatches(in:v,range:range,withTemplate:parts.count>2 ? parts[2]:"")
            }
        }
        return values.filter{!$0.isEmpty}
    }
    private func jsList(_ code:String,_ input:String)throws ->[String] {
        let output=try script.eval(code,result:input)
        return (output as? [Any])?.map{string($0)} ?? [string(output)]
    }
    private func css(_ raw:String,_ input:String,_ nodes:Bool)throws ->[String] {
        let css=raw.lowercased().hasPrefix("@css:") ? String(raw.dropFirst(5)):raw
        var fields=css.components(separatedBy:"@")
        let attrs=["text","textNodes","ownText","html","all","href","src","data-src","content","title","value","alt"]
        var attr="text"
        if !nodes && (fields.count>1 || attrs.contains(css)) {attr=fields.removeLast()}
        let doc=try SwiftSoup.parse(input)
        var items:[Element]=[doc]
        for field in fields where !field.isEmpty {
            var sel=field
            var index:Int?
            if let r=sel.range(of:#"(\.-?\d+|\[-?\d+\])$"#,options:.regularExpression) {
                index=Int(sel[r].trimmingCharacters(in:CharacterSet(charactersIn:".[]")))
                sel=String(sel[..<r.lowerBound])
            }
            for (prefix,replace) in [("class.","."),("id.","#"),("tag.","")] where sel.hasPrefix(prefix) {sel=replace+sel.dropFirst(prefix.count)}
            if sel.hasPrefix("text.") {sel=":contains(\(sel.dropFirst(5)))"}
            items=try items.flatMap { element -> [Element] in
                let found=sel=="children" ? Array(element.children()):Array(try element.select(sel))
                guard let index else {return found}
                let i=index<0 ? found.count+index:index
                return found.indices.contains(i) ? [found[i]]:[]
            }
        }
        if fields.isEmpty && ["href","src","title","alt","data-src","content","value"].contains(attr) {
            items=Array(try doc.select("[\(attr)]").prefix(1))
        }
        return try items.map{element in
            if nodes {return try element.outerHtml()}
            switch attr {
            case "text":return try element.text()
            case "textNodes":return element.textNodes().map{$0.text()}.joined(separator:"\n")
            case "ownText":return element.ownText()
            case "html":return try element.html()
            case "all":return try element.outerHtml()
            default:return try element.attr(attr)
            }
        }
    }
}

