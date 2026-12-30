// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// UIKit supplies editing, native Find/Replace, selection handles, undo/redo and IME.
/// The gutter is outside the editable text so its numbers are never saved/copied as source characters.
struct FileTextEditor:UIViewRepresentable {
    @Binding var text:String
    let fileName:String,readOnly:Bool,findRequest:Int
    var language:CodeHighlightMode = .automatic
    var showLineNumbers=true
    var fontSize:Double=14
    var undoRequest=0,redoRequest=0
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->NativeCodeEditor {
        let host=NativeCodeEditor(frame:.zero)
        let view=host.editor
        view.accessibilityLabel="文件内容";view.delegate=context.coordinator
        view.text=text;view.isEditable = !readOnly
        context.coordinator.parent=self
        context.coordinator.configure(host)
        context.coordinator.refresh(host,immediate:true)
        return host
    }
    func updateUIView(_ host:NativeCodeEditor,context:Context) {
        let coordinator=context.coordinator,view=host.editor
        let languageChanged=coordinator.parent.language != language || coordinator.parent.fileName != fileName
        let lineSettingChanged=coordinator.parent.showLineNumbers != showLineNumbers || coordinator.parent.fontSize != fontSize
        coordinator.parent=self;coordinator.configure(host)
        if view.text != text && view.markedTextRange == nil {
            let selection=view.selectedRange,offset=view.contentOffset
            view.text=text
            let count=text.utf16.count
            let location=min(selection.location,count)
            view.selectedRange=NSRange(location:location,length:min(selection.length,count-location))
            view.setContentOffset(offset,animated:false)
            coordinator.refresh(host,immediate:true)
        }else if languageChanged || lineSettingChanged {
            coordinator.refresh(host,immediate:true)
        }
        if coordinator.lastFind != findRequest {
            coordinator.lastFind=findRequest;view.findInteraction?.presentFindNavigator(showingReplace:!readOnly)
        }
        if coordinator.lastUndo != undoRequest {coordinator.lastUndo=undoRequest;if !readOnly {Task{@MainActor [weak view] in view?.undoManager?.undo()}}}
        if coordinator.lastRedo != redoRequest {coordinator.lastRedo=redoRequest;if !readOnly {Task{@MainActor [weak view] in view?.undoManager?.redo()}}}
    }
    static func dismantleUIView(_ host:NativeCodeEditor,coordinator:Coordinator){
        coordinator.cancel();host.editor.delegate=nil
    }
    @MainActor final class Coordinator:NSObject,UITextViewDelegate {
        var parent:FileTextEditor,lastFind=0,lastUndo=0,lastRedo=0
        private var refreshTask:Task<Void,Never>?
        private var refreshID=UUID()
        private var applyingHighlight=false
        private var hasHighlightedText=false
        init(_ p:FileTextEditor){parent=p}
        func configure(_ host:NativeCodeEditor){
            let view=host.editor
            view.isEditable = !parent.readOnly
            let requested=parent.fontSize.isFinite ? parent.fontSize:14
            let base=CGFloat(max(11,min(24,requested)))
            let font=UIFontMetrics(forTextStyle:.body).scaledFont(for:.monospacedSystemFont(ofSize:base,weight:.regular))
            if view.font != font && view.markedTextRange == nil {view.font=font;view.typingAttributes[.font]=font}
            host.font=font;host.numbersEnabled=parent.showLineNumbers
        }
        func textViewDidChange(_ textView:UITextView){
            guard !applyingHighlight else{return}
            parent.text=textView.text
            guard let host=textView.superview as? NativeCodeEditor else{return}
            let source=textView.text ?? ""
            host.lineIndex=parent.showLineNumbers && textView.markedTextRange==nil && source.utf16.count<=CodeSyntax.maximumUTF16 ? CodeLineIndex(source):nil
            refresh(host,immediate:false)
        }
        func scrollViewDidScroll(_ scrollView:UIScrollView){(scrollView.superview as? NativeCodeEditor)?.redrawGutter()}
        func textViewDidChangeSelection(_ textView:UITextView){guard !applyingHighlight else{return};if let host=textView.superview as? NativeCodeEditor {host.redrawGutter();if parent.showLineNumbers && host.lineIndex==nil && textView.markedTextRange==nil && refreshTask==nil {refresh(host,immediate:false)}}}
        func textViewDidEndEditing(_ textView:UITextView){if let host=textView.superview as? NativeCodeEditor{refresh(host,immediate:true)}}
        func cancel(){refreshID=UUID();refreshTask?.cancel();refreshTask=nil}
        func refresh(_ host:NativeCodeEditor,immediate:Bool){
            cancel()
            let snapshot=host.editor.text ?? "", mode=parent.language.resolved(for:parent.fileName),numbers=parent.showLineNumbers,id=refreshID
            refreshTask=Task { @MainActor [weak self,weak host] in
                defer{if let self,self.refreshID==id {self.refreshTask=nil}}
                if !immediate {try? await Task.sleep(for:.milliseconds(100))}
                guard let host, !Task.isCancelled,host.editor.markedTextRange == nil,host.editor.text==snapshot else{return}
                host.lineIndex=numbers ? CodeLineIndex(snapshot):nil
                self?.applyHighlight(CodeSyntax.tokens(snapshot,mode:mode),to:host.editor)
                host.redrawGutter()
            }
        }
        /// UIKit's TextKit 1 NSLayoutManager has no AppKit temporary-attribute API.
        /// Edit only the foreground-color runs on NSTextStorage, never its source characters.
        /// Keeping editing group, selection, scroll, typing state and undo registration separate
        /// prevents re-tokenization from becoming a user edit.
        private func applyHighlight(_ tokens:[CodeToken],to view:UITextView) {
            guard !applyingHighlight,view.markedTextRange==nil else{return}
            let storage=view.textStorage,count=storage.length
            guard count>0 else{hasHighlightedText=false;return}
            guard hasHighlightedText || !tokens.isEmpty else{return}
            let selection=view.selectedRange,offset=view.contentOffset
            var typing=view.typingAttributes
            typing[.foregroundColor]=UIColor.label
            let undo=view.undoManager
            let wasRegistering=undo?.isUndoRegistrationEnabled == true
            applyingHighlight=true
            if wasRegistering{undo?.disableUndoRegistration()}
            defer{if wasRegistering{undo?.enableUndoRegistration()};applyingHighlight=false}
            storage.beginEditing()
            storage.addAttribute(.foregroundColor,value:UIColor.label,range:NSRange(location:0,length:count))
            for token in tokens where token.range.location>=0 && NSMaxRange(token.range)<=count {
                storage.addAttribute(.foregroundColor,value:Self.color(token.style),range:token.range)
            }
            storage.endEditing()
            if view.selectedRange != selection{view.selectedRange=selection}
            if view.contentOffset != offset{view.setContentOffset(offset,animated:false)}
            if view.typingAttributes[.foregroundColor] as? UIColor != UIColor.label{view.typingAttributes=typing}
            hasHighlightedText = !tokens.isEmpty
        }
        private static func color(_ style:CodeTokenStyle)->UIColor {
            switch style {
            case .string:return .systemGreen
            case .key:return .systemBlue
            case .comment:return .secondaryLabel
            case .literal:return .systemPurple
            case .number:return .systemOrange
            case .directive:return .systemIndigo
            case .variable:return .systemTeal
            case .operatorToken:return .secondaryLabel
            }
        }
    }
}
@MainActor final class NativeCodeEditor:UIView {
    let editor=UITextView(usingTextLayoutManager:false)
    private let gutter=LineNumberGutter()
    private var numberDigits=2
    var lineIndex:CodeLineIndex? {didSet{if let lineIndex{let digits=max(2,String(lineIndex.count).count);if digits != numberDigits {numberDigits=digits;setNeedsLayout()}};redrawGutter()}}
    var numbersEnabled=true {didSet{if numbersEnabled != oldValue{setNeedsLayout();redrawGutter()}}}
    var font=UIFont.monospacedSystemFont(ofSize:14,weight:.regular) {didSet{if font != oldValue{setNeedsLayout();redrawGutter()}}}
    override init(frame:CGRect){
        super.init(frame:frame)
        backgroundColor = .systemBackground
        editor.backgroundColor = .systemBackground
        editor.textColor = .label
        editor.adjustsFontForContentSizeCategory=true;editor.contentInsetAdjustmentBehavior = .never
        editor.textContainerInset = .init(top:12,left:8,bottom:22,right:12)
        editor.autocorrectionType = .no;editor.autocapitalizationType = .none;editor.smartDashesType = .no;editor.smartQuotesType = .no;editor.smartInsertDeleteType = .no
        editor.isFindInteractionEnabled=true
        addSubview(editor);addSubview(gutter);gutter.owner=self
        gutter.isAccessibilityElement=false;gutter.accessibilityElementsHidden=true;gutter.isUserInteractionEnabled=false
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
    override func layoutSubviews(){
        super.layoutSubviews()
        let width=numbersEnabled ? ceil(CGFloat(numberDigits)*font.pointSize*0.61+14):0
        let gutterWidth=min(width,max(0,bounds.width/3))
        gutter.isHidden = !numbersEnabled
        gutter.frame=CGRect(x:0,y:0,width:gutterWidth,height:bounds.height)
        editor.frame=CGRect(x:gutterWidth,y:0,width:max(0,bounds.width-gutterWidth),height:bounds.height)
        redrawGutter()
    }
    func redrawGutter(){if numbersEnabled{gutter.setNeedsDisplay()}}
}
@MainActor private final class LineNumberGutter:UIView {
    weak var owner:NativeCodeEditor?
    override func traitCollectionDidChange(_ previousTraitCollection:UITraitCollection?){super.traitCollectionDidChange(previousTraitCollection);setNeedsDisplay()}
    override func draw(_ rect:CGRect){
        UIColor.secondarySystemBackground.setFill();UIRectFill(rect)
        let scale=max(1,traitCollection.displayScale);UIColor.separator.setFill();UIRectFill(CGRect(x:bounds.maxX-1/scale,y:0,width:1/scale,height:bounds.height))
        guard let owner,let index=owner.lineIndex,index.complete,let ctx=UIGraphicsGetCurrentContext(),bounds.width>0 else{return}
        let editor=owner.editor,manager=editor.layoutManager,container=editor.textContainer
        let top=editor.textContainerInset.top-editor.contentOffset.y
        let visible=CGRect(x:0,y:max(0,-top),width:max(1,container.size.width),height:bounds.height+max(0,top))
        let glyphs=manager.glyphRange(forBoundingRect:visible,in:container)
        let small=UIFont.monospacedSystemFont(ofSize:owner.font.pointSize*0.83,weight:.regular)
        let focused=owner.lineIndex?.line(containing:editor.selectedRange.location)
        let lineHeight=owner.font.lineHeight
        func paint(_ number:Int,y:CGFloat){
            guard y+lineHeight>0,y<bounds.height else{return}
            let current=number==focused, f=current ? UIFont.monospacedSystemFont(ofSize:small.pointSize,weight:.semibold):small
            let string=String(number) as NSString,attrs:[NSAttributedString.Key:Any]=[.font:f,.foregroundColor:current ? UIColor.secondaryLabel:UIColor.tertiaryLabel]
            let size=string.size(withAttributes:attrs)
            string.draw(at:CGPoint(x:max(2,bounds.width-size.width-6),y:y+(lineHeight-size.height)/2),withAttributes:attrs)
        }
        ctx.saveGState();ctx.clip(to:bounds);defer{ctx.restoreGState()}
        if glyphs.length>0 {
            manager.enumerateLineFragments(forGlyphRange:glyphs){fragment,_,_,range,_ in
                guard range.length>0 else{return}
                let char=manager.characterIndexForGlyph(at:range.location)
                if let number=index.number(atStart:char){paint(number,y:fragment.minY+top)}
            }
        }
        if index.starts.last==index.length && (index.length==0 || editor.contentOffset.y+bounds.height>=editor.contentSize.height-2*lineHeight) {
            let extra=manager.extraLineFragmentRect
            if extra.height>0 {paint(index.count,y:extra.minY+top)}else if index.length==0{paint(1,y:top)}
        }
    }
}
