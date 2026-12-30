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
            host.invalidateFolds()
            let selection=view.selectedRange,offset=view.contentOffset
            view.text=text
            let count=text.utf16.count
            let location=min(selection.location,count)
            view.selectedRange=NSRange(location:location,length:min(selection.length,count-location))
            view.setContentOffset(offset,animated:false)
            coordinator.refresh(host,immediate:true)
        }else if languageChanged || lineSettingChanged {
            if languageChanged{host.invalidateFolds()}
            coordinator.refresh(host,immediate:true)
        }
        if coordinator.lastFind != findRequest {
            host.expandAll();coordinator.lastFind=findRequest;view.findInteraction?.presentFindNavigator(showingReplace:!readOnly)
        }
        if coordinator.lastUndo != undoRequest {coordinator.lastUndo=undoRequest;if !readOnly {host.expandAll();Task{@MainActor [weak view] in view?.undoManager?.undo()}}}
        if coordinator.lastRedo != redoRequest {coordinator.lastRedo=redoRequest;if !readOnly {host.expandAll();Task{@MainActor [weak view] in view?.undoManager?.redo()}}}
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
            host.setEditorReadOnly(parent.readOnly)
            let requested=parent.fontSize.isFinite ? parent.fontSize:14
            let base=CGFloat(max(11,min(24,requested)))
            let font=UIFontMetrics(forTextStyle:.body).scaledFont(for:.monospacedSystemFont(ofSize:base,weight:.regular))
            if view.font != font && view.markedTextRange == nil {view.font=font;view.typingAttributes[.font]=font}
            host.font=font;host.numbersEnabled=parent.showLineNumbers
            host.foldMode=parent.language.resolved(for:parent.fileName)
            host.foldingEnabled=[.json,.yaml,.nginx].contains(host.foldMode) && parent.text.utf16.count<=CodeSyntax.maximumUTF16
        }
        func textViewDidChange(_ textView:UITextView){
            guard !applyingHighlight,let host=textView.superview as? NativeCodeEditor,host.editor===textView else{return}
            host.invalidateFolds()
            parent.text=textView.text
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
                host.lineIndex=numbers || [.json,.yaml,.nginx].contains(mode) ? CodeLineIndex(snapshot):nil
                host.installFolds(CodeFoldIndex(snapshot,mode:mode))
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
        fileprivate static func color(_ style:CodeTokenStyle)->UIColor {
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
@MainActor final class NativeCodeEditor:UIView,UITextViewDelegate {
    let editor=UITextView(usingTextLayoutManager:false)
    private let foldedEditor=UITextView(usingTextLayoutManager:false)
    private let gutter=LineNumberGutter()
    private let banner=UIStackView()
    private let explanation=UILabel(),expandButton=UIButton(type:.system)
    private var projection:CodeFoldPreview?
    private var projectedLines:CodeLineIndex?
    private(set) var folds:CodeFoldIndex?
    private(set) var collapsedLines=Set<Int>()
    var isFolded:Bool {projection != nil}
    var previewText:String? {projection?.text}
    var displayEditor:UITextView {isFolded ? foldedEditor:editor}
    var displayLineIndex:CodeLineIndex? {isFolded ? projectedLines:lineIndex}
    var foldMode=CodeHighlightMode.plain
    var foldingEnabled=false {didSet{if foldingEnabled != oldValue{setNeedsLayout();redrawGutter()}}}
    private var numberDigits=2
    var lineIndex:CodeLineIndex? {didSet{if let lineIndex{let digits=max(2,String(lineIndex.count).count);if digits != numberDigits {numberDigits=digits;setNeedsLayout()}};redrawGutter()}}
    var numbersEnabled=true {didSet{if numbersEnabled != oldValue{setNeedsLayout();redrawGutter()}}}
    var font=UIFont.monospacedSystemFont(ofSize:14,weight:.regular) {didSet{if font != oldValue{foldedEditor.font=font;setNeedsLayout();redrawGutter()}}}
    override init(frame:CGRect){
        super.init(frame:frame)
        backgroundColor = .systemBackground
        for view in [editor,foldedEditor] {
            view.backgroundColor = .systemBackground;view.textColor = .label
            view.adjustsFontForContentSizeCategory=true;view.contentInsetAdjustmentBehavior = .never
            view.textContainerInset = .init(top:12,left:8,bottom:22,right:12)
            view.autocorrectionType = .no;view.autocapitalizationType = .none;view.smartDashesType = .no;view.smartQuotesType = .no;view.smartInsertDeleteType = .no
        }
        editor.isFindInteractionEnabled=true
        foldedEditor.isEditable=false;foldedEditor.isSelectable=false;foldedEditor.isFindInteractionEnabled=false
        foldedEditor.accessibilityLabel="折叠预览，只读";foldedEditor.font=font;foldedEditor.delegate=self
        foldedEditor.isHidden=true
        banner.axis = .horizontal;banner.alignment = .center;banner.spacing=8
        banner.isLayoutMarginsRelativeArrangement=true;banner.layoutMargins=UIEdgeInsets(top:0,left:12,bottom:0,right:8)
        banner.backgroundColor = .secondarySystemBackground
        explanation.text="折叠预览 · 展开后可编辑";explanation.font = .preferredFont(forTextStyle:.footnote);explanation.textColor = .secondaryLabel
        explanation.adjustsFontForContentSizeCategory=true;explanation.numberOfLines=2
        expandButton.setTitle("全部展开",for:.normal);expandButton.titleLabel?.font = .preferredFont(forTextStyle:.subheadline)
        expandButton.setContentCompressionResistancePriority(.required,for:.horizontal);expandButton.accessibilityIdentifier="fileEditor.expandAll"
        expandButton.addTarget(self,action:#selector(expandPressed),for:.touchUpInside)
        banner.addArrangedSubview(explanation);banner.addArrangedSubview(expandButton);banner.isHidden=true

        addSubview(editor);addSubview(foldedEditor);addSubview(gutter);addSubview(banner);gutter.owner=self
        gutter.isAccessibilityElement=false;gutter.isUserInteractionEnabled=true
    }
    required init?(coder:NSCoder){fatalError("init(coder:) is not supported")}
    override func layoutSubviews(){
        super.layoutSubviews()
        let numberWidth=numbersEnabled ? ceil(CGFloat(numberDigits)*font.pointSize*0.61+10):0
        let width=numberWidth+(foldingEnabled ? 30:0)
        let gutterWidth=min(width,max(0,bounds.width/3))
        gutter.isHidden = !numbersEnabled && !foldingEnabled
        let bannerHeight:CGFloat=isFolded ? 48:0
        banner.frame=CGRect(x:0,y:0,width:bounds.width,height:bannerHeight)
        gutter.frame=CGRect(x:0,y:bannerHeight,width:gutterWidth,height:max(0,bounds.height-bannerHeight))
        // Leave the actual text editor's height and offset unchanged throughout preview.
        editor.frame=CGRect(x:gutterWidth,y:0,width:max(0,bounds.width-gutterWidth),height:bounds.height)
        foldedEditor.frame=CGRect(x:gutterWidth,y:bannerHeight,width:max(0,bounds.width-gutterWidth),height:max(0,bounds.height-bannerHeight))
        redrawGutter()
    }
    func setEditorReadOnly(_ readOnly:Bool){
        editor.isEditable = !readOnly
        explanation.text=readOnly ? "折叠预览 · 只读":"折叠预览 · 展开后可编辑"
    }
    func redrawGutter(){if numbersEnabled || foldingEnabled {gutter.setNeedsDisplay();gutter.setNeedsLayout()}}
    func sourceLine(forDisplayLine line:Int)->Int? {isFolded ? projection?.sourceLine(forDisplayLine:line):line}
    func installFolds(_ new:CodeFoldIndex){
        folds=new;redrawGutter()
    }
    func invalidateFolds(){
        expandAll()
        if folds != nil{folds=nil;redrawGutter()}
    }
    func toggleFold(at line:Int){
        guard editor.markedTextRange==nil,folds?.chunks[line] != nil else{return}
        if collapsedLines.contains(line){collapsedLines.remove(line)}else{collapsedLines.insert(line)}
        guard let next=folds?.preview(source:editor.text ?? "",collapsed:collapsedLines) else{expandAll();return}
        // Preview is independently rendered and non-editable. Editing and undo management remain on editor.
        editor.resignFirstResponder()
        projection=next;projectedLines=CodeLineIndex(next.text);foldedEditor.text=next.text
        let storage=foldedEditor.textStorage
        storage.beginEditing()
        if storage.length>0{storage.addAttribute(.foregroundColor,value:UIColor.label,range:NSRange(location:0,length:storage.length))}
        for token in CodeSyntax.tokens(next.text,mode:foldMode) where NSMaxRange(token.range)<=storage.length {
            storage.addAttribute(.foregroundColor,value:FileTextEditor.Coordinator.color(token.style),range:token.range)
        }
        storage.endEditing()
        editor.isHidden=true;foldedEditor.isHidden=false;banner.isHidden=false
        setNeedsLayout();layoutIfNeeded();redrawGutter()
        if let row=next.displayLine(forSourceLine:line),let index=projectedLines,index.starts.indices.contains(row-1) {
            foldedEditor.scrollRangeToVisible(NSRange(location:index.starts[row-1],length:0))
        }
    }
    @objc private func expandPressed(){expandAll()}
    func expandAll(){
        guard isFolded || !collapsedLines.isEmpty else{return}
        collapsedLines.removeAll();projection=nil;projectedLines=nil
        foldedEditor.isHidden=true;foldedEditor.text=nil;banner.isHidden=true;editor.isHidden=false
        setNeedsLayout();layoutIfNeeded();redrawGutter()
    }
    func scrollViewDidScroll(_ scrollView:UIScrollView){if scrollView===foldedEditor{redrawGutter()}}
}
@MainActor private final class LineNumberGutter:UIView {
    weak var owner:NativeCodeEditor?
    private var controls=[Int:UIButton]()
    private struct Row {let line:Int;let y:CGFloat;let height:CGFloat}
    override func traitCollectionDidChange(_ previousTraitCollection:UITraitCollection?){super.traitCollectionDidChange(previousTraitCollection);setNeedsDisplay()}
    private func visibleRows()->[Row]{
        guard let owner,let index=owner.displayLineIndex,index.complete,bounds.width>0 else{return []}
        let editor=owner.displayEditor,manager=editor.layoutManager,container=editor.textContainer
        let top=editor.textContainerInset.top-editor.contentOffset.y
        let visible=CGRect(x:0,y:max(0,-top),width:max(1,container.size.width),height:bounds.height+max(0,top))
        let glyphs=manager.glyphRange(forBoundingRect:visible,in:container),lineHeight=owner.font.lineHeight
        var rows=[Row]()
        func append(_ number:Int,y:CGFloat,height:CGFloat){
            if y+height>0,y<bounds.height,let source=owner.sourceLine(forDisplayLine:number){rows.append(.init(line:source,y:y,height:height))}
        }
        if glyphs.length>0 {
            manager.enumerateLineFragments(forGlyphRange:glyphs){fragment,_,_,range,_ in
                guard range.length>0 else{return}
                let char=manager.characterIndexForGlyph(at:range.location)
                if let number=index.number(atStart:char){append(number,y:fragment.minY+top,height:fragment.height)}
            }
        }
        if index.starts.last==index.length && (index.length==0 || editor.contentOffset.y+bounds.height>=editor.contentSize.height-2*lineHeight) {
            let extra=manager.extraLineFragmentRect
            if extra.height>0 {append(index.count,y:extra.minY+top,height:extra.height)}else if index.length==0{append(1,y:top,height:lineHeight)}
        }
        return rows
    }
    override func layoutSubviews(){
        super.layoutSubviews()
        guard let owner else{return}
        let rows=visibleRows().filter{owner.folds?.chunks[$0.line] != nil}
        let visible=Set(rows.map(\.line))
        for key in Array(controls.keys) where !visible.contains(key) {controls.removeValue(forKey:key)?.removeFromSuperview()}
        for row in rows {
            let button:UIButton
            if let existing=controls[row.line]{button=existing}
            else{
                button=UIButton(type:.system);button.tintColor = .secondaryLabel
                button.accessibilityIdentifier="fileEditor.fold.\(row.line)"
                button.tag=row.line
                button.addTarget(self,action:#selector(togglePressed(_:)),for:.touchUpInside)
                addSubview(button);controls[row.line]=button
            }
            let collapsed=owner.collapsedLines.contains(row.line)
            button.setImage(UIImage(systemName:collapsed ? "chevron.right":"chevron.down",withConfiguration:UIImage.SymbolConfiguration(pointSize:11,weight:.semibold)),for:.normal)
            button.accessibilityLabel=(collapsed ? "展开" : "折叠")+"第 \(row.line) 行代码块"
            button.accessibilityValue=collapsed ? "已折叠":"已展开"
            button.accessibilityHint="\(owner.folds?.chunks[row.line]?.hiddenCount ?? 0) 行"
            let width=min(30,bounds.width)
            button.frame=CGRect(x:bounds.width-width,y:row.y,width:width,height:row.height)
        }
    }
    @objc private func togglePressed(_ sender:UIButton){owner?.toggleFold(at:sender.tag)}
    override func draw(_ rect:CGRect){
        UIColor.secondarySystemBackground.setFill();UIRectFill(rect)
        let scale=max(1,traitCollection.displayScale);UIColor.separator.setFill();UIRectFill(CGRect(x:bounds.maxX-1/scale,y:0,width:1/scale,height:bounds.height))
        guard let owner,owner.numbersEnabled,let ctx=UIGraphicsGetCurrentContext(),bounds.width>0 else{return}
        let small=UIFont.monospacedSystemFont(ofSize:owner.font.pointSize*0.83,weight:.regular)
        let focused=owner.isFolded ? nil:owner.lineIndex?.line(containing:owner.editor.selectedRange.location)
        let right:CGFloat=owner.foldingEnabled ? 30:0
        ctx.saveGState();ctx.clip(to:bounds);defer{ctx.restoreGState()}
        for row in visibleRows(){
            let current=row.line==focused, f=current ? UIFont.monospacedSystemFont(ofSize:small.pointSize,weight:.semibold):small
            let string=String(row.line) as NSString,attrs:[NSAttributedString.Key:Any]=[.font:f,.foregroundColor:current ? UIColor.secondaryLabel:UIColor.tertiaryLabel]
            let size=string.size(withAttributes:attrs)
            string.draw(at:CGPoint(x:max(2,bounds.width-size.width-6-right),y:row.y+(row.height-size.height)/2),withAttributes:attrs)
        }
    }
}
