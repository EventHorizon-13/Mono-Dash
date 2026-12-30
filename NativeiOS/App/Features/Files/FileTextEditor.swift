// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit
// UIKit provides the iOS Find/Replace navigator, selection handles, undo/redo, hardware shortcuts and dictation.
struct FileTextEditor:UIViewRepresentable {
    @Binding var text:String
    let fileName:String,readOnly:Bool,findRequest:Int
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->UITextView{
        let view=UITextView(usingTextLayoutManager:false)
        view.font=UIFontMetrics(forTextStyle:.body).scaledFont(for:.monospacedSystemFont(ofSize:15,weight:.regular))
        view.adjustsFontForContentSizeCategory=true;view.textContainerInset = .init(top:12,left:12,bottom:22,right:12)
        view.autocorrectionType = .no;view.autocapitalizationType = .none;view.smartDashesType = .no;view.smartQuotesType = .no;view.smartInsertDeleteType = .no
        view.isFindInteractionEnabled=true;view.delegate=context.coordinator;view.text=text;view.isEditable = !readOnly;view.accessibilityLabel="文件内容"
        context.coordinator.highlight(view);return view
    }
    func updateUIView(_ view:UITextView,context:Context){
        context.coordinator.parent=self
        if view.text != text && view.markedTextRange == nil {view.text=text;context.coordinator.highlight(view)}
        view.isEditable = !readOnly
        if context.coordinator.lastFind != findRequest {context.coordinator.lastFind=findRequest;view.findInteraction?.presentFindNavigator(showingReplace:!readOnly)}
    }
    final class Coordinator:NSObject,UITextViewDelegate {
        var parent:FileTextEditor,lastFind=0
        init(_ p:FileTextEditor){parent=p}
        func textViewDidChange(_ textView:UITextView){parent.text=textView.text;if textView.markedTextRange == nil {highlight(textView)}}
        func highlight(_ v:UITextView){
            let file=parent.fileName.lowercased(), s=(v.text ?? "") as NSString
            guard s.length<=48_000, ["json","yaml","yml","conf"].contains((file as NSString).pathExtension),s.length>0 else{return}
            let region=NSRange(location:0,length:s.length)
            v.textStorage.beginEditing(); defer { v.textStorage.endEditing() }; v.textStorage.addAttribute(.foregroundColor,value:UIColor.label,range:region)
            let patterns:[(String,UIColor)] = file.hasSuffix(".json") ?
                [(#""(?:[^"\\]|\\.)*"(?=\s*:)"#,.systemBlue),(#"\b(true|false|null)\b"#,.systemPurple)] :
                [(#"(?m)^\s*[\w.-]+(?=\s*:)"#,.systemBlue),(#"(?m)(?:^|\s)#[^\n]*"#,.secondaryLabel)]
            for (p,c) in patterns { if let r=try? NSRegularExpression(pattern:p){r.enumerateMatches(in:s as String,range:region){m,_,_ in
                if let m{v.textStorage.addAttribute(.foregroundColor,value:c,range:m.range)}
            }}}
        }
    }
}

