import SwiftUI
import UIKit
import CoreText

enum Style {
    static let themes=["跟随系统","纸白","暖页","豆绿","夜色"]
    static let colors:[(UIColor,UIColor)]=[
        (.systemBackground,.label),(.white,.black),
        (UIColor(red:0.97,green:0.93,blue:0.84,alpha:1),UIColor(red:0.26,green:0.20,blue:0.15,alpha:1)),
        (UIColor(red:0.84,green:0.91,blue:0.83,alpha:1),UIColor(red:0.11,green:0.20,blue:0.16,alpha:1)),
        (UIColor(white:0.09,alpha:1),UIColor(white:0.74,alpha:1))
    ]
    static func palette(_ prefs:Preferences)->(UIColor,UIColor) {
        let base=colors[min(max(prefs.theme,0),colors.count-1)]
        let background=UIColor(hex:prefs.backgroundHex) ?? base.0
        let text=UIColor(hex:prefs.textHex) ?? base.1
        return (background.withAlphaComponent(min(1,max(0,prefs.backgroundAlpha/100))),text)
    }
    static func register(_ file:URL)->String? {
        CTFontManagerRegisterFontsForURL(file as CFURL,.process,nil)
        guard let data=CGDataProvider(url:file as CFURL),let font=CGFont(data),let name=font.postScriptName else {return nil}
        return name as String
    }
    static func font(_ prefs:Preferences)->UIFont {
        if !prefs.font.isEmpty,let face=UIFont(name:prefs.font,size:prefs.size) {
            let traits=prefs.weight==1 ? UIFontDescriptor.SymbolicTraits.traitBold:prefs.weight==2 ? .traitCondensed:[]
            if !traits.isEmpty,let adjusted=face.fontDescriptor.withSymbolicTraits(traits) {return UIFont(descriptor:adjusted,size:prefs.size)}
            return face
        }
        let weight:UIFont.Weight=prefs.weight==1 ? .semibold:prefs.weight==2 ? .light:.regular
        return .systemFont(ofSize:prefs.size,weight:weight)
    }
    static func attributed(_ text:String,_ prefs:Preferences,images:[String:UIImage],size:CGSize)->NSAttributedString {
        let p=NSMutableParagraphStyle()
        p.lineSpacing=prefs.spacing;p.paragraphSpacing=prefs.paragraph;p.firstLineHeadIndent=prefs.indent*prefs.size;p.lineBreakMode = .byCharWrapping
        p.alignment = .justified
        var attributes:[NSAttributedString.Key:Any]=[.font:font(prefs),.foregroundColor:palette(prefs).1,.paragraphStyle:p,.kern:prefs.letterSpacing]
        if prefs.underline {attributes[.underlineStyle]=NSUnderlineStyle.single.rawValue}
        let result=NSMutableAttributedString(string:text,attributes:attributes)
        if let regex=try? NSRegularExpression(pattern:#"\[\[img:(.*?)\]\]"#) {
            for match in regex.matches(in:text,range:NSRange(location:0,length:result.length)).reversed(){
                let key=(text as NSString).substring(with:match.range(at:1))
                let attachment=NSTextAttachment()
                let img=images[key] ?? UIImage(systemName:"photo")
                attachment.image=img
                if let img {
                    let factor=min(max(1,size.width-8)/max(1,img.size.width),max(1,size.height*0.75)/max(1,img.size.height),images[key]==nil ? 1:3)
                    attachment.bounds=CGRect(x:0,y:0,width:img.size.width*factor,height:img.size.height*factor)
                }
                // Preserve the UTF-16 character positions used by Android progress records.
                let filler=NSAttributedString(string:String(repeating:"\u{200B}",count:match.range.length-1),attributes:[.font:UIFont.systemFont(ofSize:1)])
                result.replaceCharacters(in:match.range,with:filler)
                result.insert(NSAttributedString(attachment:attachment),at:match.range.location)
            }
        }
        return result
    }
    static func ranges(_ text:NSAttributedString,size:CGSize)->[NSRange] {
        guard size.width>40,size.height>50,text.length>0 else{return []}
        let storage=NSTextStorage(attributedString:text)
        let layout=NSLayoutManager()
        storage.addLayoutManager(layout)
        var result=[NSRange](),end=0
        while end<text.length {
            let box=NSTextContainer(size:size);box.lineFragmentPadding=0
            layout.addTextContainer(box)
            let range=layout.characterRange(forGlyphRange:layout.glyphRange(for:box),actualGlyphRange:nil)
            guard NSMaxRange(range)>end else {break}
            result.append(range);end=NSMaxRange(range)
        }
        return result
    }
    static func totalProgress(chapterIndex:Int,chapterCount:Int,offset:Int,chapterLength:Int)->String {
        guard chapterCount>0 else {return "0.0%"}
        let index=min(max(0,chapterIndex),chapterCount-1)
        let fraction=chapterLength>0 ? min(1.0,max(0.0,Double(offset)/Double(chapterLength))):0.0
        let percent=min(100.0,max(0.0,(Double(index)+fraction)/Double(chapterCount)*100.0))
        return String(format:"%.1f%%",percent)
    }
}
extension UIColor {
    convenience init?(hex:String) {
        var value=hex.trimmingCharacters(in:CharacterSet(charactersIn:"#"))
        if value.count==3 {value=value.map{"\($0)\($0)"}.joined()}
        guard value.count==6,let number=UInt(value,radix:16) else{return nil}
        self.init(red:CGFloat((number>>16)&255)/255,green:CGFloat((number>>8)&255)/255,blue:CGFloat(number&255)/255,alpha:1)
    }
    var hex:String {
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        getRed(&r,green:&g,blue:&b,alpha:&a)
        return String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))
    }
}
struct PageText:UIViewRepresentable {
    var text:NSAttributedString
    var position:Int
    var jump:Int
    var highlight:NSRange?
    var onRead:(Int)->Void
    var onEnd:(Int)->Void
    class Delegate:NSObject,UITextViewDelegate {
        var parent:PageText
        var last = -1
        var marked:NSRange?
        init(_ view:PageText){parent=view}
        func scrollViewDidScroll(_ scrollView:UIScrollView) {
            guard let view=scrollView as? UITextView,view.isDragging || view.isDecelerating else {return}
            let at=view.layoutManager.characterIndex(for:CGPoint(x:2,y:max(0,view.contentOffset.y+2)),in:view.textContainer,fractionOfDistanceBetweenInsertionPoints:nil)
            parent.onRead(at)
        }
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){
            if scrollView.contentOffset.y < -64 {parent.onEnd(-1)}
            else if scrollView.contentOffset.y>max(0,scrollView.contentSize.height-scrollView.bounds.height)+64 {parent.onEnd(1)}
        }
    }
    func makeCoordinator()->Delegate {Delegate(self)}
    static func create()->UITextView {
        let view=UITextView(usingTextLayoutManager:false)
        view.isEditable=false;view.isSelectable=false;view.backgroundColor = .clear
        view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0
        view.contentInsetAdjustmentBehavior = .never
        return view
    }
    func makeUIView(context:Context)->UITextView {
        let view=Self.create();view.delegate=context.coordinator;view.alwaysBounceVertical=true;return view
    }
    func updateUIView(_ view:UITextView,context:Context){
        let d=context.coordinator
        let changed=d.parent.text !== text || view.attributedText.length != text.length
        d.parent=self
        if changed || d.marked != highlight {
            let copy=NSMutableAttributedString(attributedString:text)
            if let highlight,NSMaxRange(highlight)<=text.length {copy.addAttribute(.backgroundColor,value:UIColor.systemYellow.withAlphaComponent(0.4),range:highlight)}
            let point=view.contentOffset;view.attributedText=copy;view.contentOffset=point;d.marked=highlight
        }
        if changed || d.last != jump {
            d.last=jump
            DispatchQueue.main.async {
                guard d.last==jump,position>=0,position<view.attributedText.length else{return}
                view.layoutIfNeeded()
                let range=NSRange(location:position,length:1)
                let glyph=view.layoutManager.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
                let y=view.layoutManager.boundingRect(forGlyphRange:glyph,in:view.textContainer).minY
                let top=min(y,max(0,view.contentSize.height-view.bounds.height))
                view.setContentOffset(CGPoint(x:0,y:max(0,top)),animated:false)
            }
        }
    }
}
struct PagedText:UIViewControllerRepresentable {
    let text:NSAttributedString
    let ranges:[NSRange]
    let current:Int
    let mode:Int
    let mark:NSRange?
    let background:UIColor
    let onPage:(Int)->Void
    class Controller:UIViewController {
        var index=0
        let page=PageText.create()
        override func loadView(){page.isScrollEnabled=false;view=page}
    }
    class Coordinator:NSObject,UIPageViewControllerDataSource,UIPageViewControllerDelegate {
        var parent:PagedText
        init(_ parent:PagedText){self.parent=parent}
        func controller(_ i:Int)->Controller? {
            guard parent.ranges.indices.contains(i) else{return nil}
            let c=Controller();c.index=i
            let r=parent.ranges[i]
            let content=NSMutableAttributedString(attributedString:parent.text.attributedSubstring(from:r))
            if let mark=parent.mark,let hit=mark.intersection(r) {content.addAttribute(.backgroundColor,value:UIColor.systemYellow.withAlphaComponent(0.45),range:NSRange(location:hit.location-r.location,length:hit.length))}
            c.page.attributedText=content
            if parent.mode==3 { c.page.backgroundColor=parent.background }
            return c
        }
        func pageViewController(_ p:UIPageViewController,viewControllerBefore c:UIViewController)->UIViewController? {controller(((c as? Controller)?.index ?? 0)-1)}
        func pageViewController(_ p:UIPageViewController,viewControllerAfter c:UIViewController)->UIViewController? {controller(((c as? Controller)?.index ?? 0)+1)}
        func pageViewController(_ p:UIPageViewController,didFinishAnimating finished:Bool,previousViewControllers:[UIViewController],transitionCompleted completed:Bool) {
            if completed,let c=p.viewControllers?.first as? Controller {parent.onPage(c.index)}
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeUIViewController(context:Context)->UIPageViewController {
        let vc=UIPageViewController(transitionStyle:mode==3 ? .pageCurl:.scroll,navigationOrientation:.horizontal)
        vc.delegate=context.coordinator;vc.dataSource=context.coordinator
        return vc
    }
    func updateUIViewController(_ vc:UIPageViewController,context:Context){
        let d=context.coordinator
        let update=d.parent.text !== text
            || d.parent.mark != mark
            || d.parent.ranges != ranges
            || !d.parent.background.isEqual(background)
        d.parent=self
        let old=(vc.viewControllers?.first as? Controller)?.index
        if (update || old != current),let c=d.controller(current) {
            vc.setViewControllers([c],direction:(old ?? 0)<=current ? .forward:.reverse,animated:old != nil && !update)
        }
    }
}

