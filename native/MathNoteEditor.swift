import AppKit
import SwiftUI

// Ghost result is drawn by the text view; it never becomes note content until accepted.
final class InlineMathTextView: NSTextView, NSLayoutManagerDelegate {
  var formulaDisplays: [InlineFormulaDisplay] = []
  var lastStyledText: String?
  var lastStyledLine: Int = -1
  var lastStyledInterior: [Int] = []
  var lastStyleWidth: CGFloat = 0
  var styleApplyCount = 0
  private var styleWork: DispatchWorkItem?
  private var lastTypedAt: CFTimeInterval = 0
  private var dismissed: String?
  // TextKit sends text and selection notifications in the same keystroke.
  // Coalesce them; do not make the entire note alternate between two layouts.
  func scheduleStyleRefresh(typed: Bool = false) {
    guard richFormattingEnabled else {
      needsDisplay = true
      return
    }
    if typed { lastTypedAt = CACurrentMediaTime() }
    styleWork?.cancel()
    let delay = max(0.035, 0.16 - (CACurrentMediaTime() - lastTypedAt))
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.styleWork = nil
      self.styleMarkdown()
      self.needsDisplay = true
    }
    styleWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }
  func resetStyleCache() {
    styleWork?.cancel()
    styleWork = nil
    lastStyledText = nil
    lastStyledLine = -1
    lastStyledInterior = []
    formulaDisplays = []
  }
  override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool
  {
    guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else {
      return false
    }
    guard richFormattingEnabled, let replacementString, let storage = textStorage,
      affectedCharRange.location != NSNotFound, NSMaxRange(affectedCharRange) <= storage.length
    else { return true }
    // Revealing only the formula being edited avoids tiny inherited glyphs and stale overlays.
    // Preserve the reserved paragraph height while typing; the settled pass recalculates it.
    let old = formulaDisplays
    let delta = (replacementString as NSString).length - affectedCharRange.length
    let hit = old.filter { item in
      if affectedCharRange.length == 0 {
        return affectedCharRange.location >= item.range.location
          && affectedCharRange.location <= NSMaxRange(item.range)
      }
      return NSIntersectionRange(item.range, affectedCharRange).length > 0
    }
    let undo = undoManager
    let enabled = undo?.isUndoRegistrationEnabled ?? false
    if enabled { undo?.disableUndoRegistration() }
    if !hit.isEmpty {
      storage.beginEditing()
      for item in hit where NSMaxRange(item.range) <= storage.length {
        storage.addAttributes(
          [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor],
          range: item.range)
        storage.removeAttribute(.kern, range: item.range)
        storage.removeAttribute(.baselineOffset, range: item.range)
        storage.removeAttribute(.ligature, range: item.range)
      }
      storage.endEditing()
    }
    if enabled { undo?.enableUndoRegistration() }
    formulaDisplays = old.compactMap { item in
      if hit.contains(where: { $0.range == item.range }) { return nil }
      if item.range.location >= NSMaxRange(affectedCharRange) {
        return InlineFormulaDisplay(
          range: NSRange(location: item.range.location + delta, length: item.range.length),
          box: item.box)
      }
      return item
    }
    lastStyledText = nil
    typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor]
    return true
  }
  var richFormattingEnabled = false
  var pending: String? {
    let range = selectedRange()
    let key = "\(range.location):\(string)"
    if dismissed == key { return nil }
    return LocalMath.noteSuggestion(text: string, selection: range)
  }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    resetStyleCache()
    scheduleStyleRefresh()
    needsDisplay = true
  }
  override func becomeFirstResponder() -> Bool {
    let ok = super.becomeFirstResponder()
    needsDisplay = true
    return ok
  }
  override func resignFirstResponder() -> Bool {
    let ok = super.resignFirstResponder()
    needsDisplay = true
    return ok
  }
  override func mouseDown(with event: NSEvent) {
    if richFormattingEnabled, let lm = layoutManager, let container = textContainer {
      let at = convert(event.locationInWindow, from: nil)
      let p = NSPoint(x: at.x - textContainerOrigin.x, y: at.y - textContainerOrigin.y)
      let i = lm.characterIndex(
        for: p, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
      let ns = string as NSString
      if i < ns.length {
        let r = ns.lineRange(for: NSRange(location: i, length: 0))
        let first = ns.substring(with: NSRange(location: r.location, length: 1))
        if (first == "☐" || first == "☑") && i == r.location {
          insertText(
            first == "☐" ? "☑" : "☐", replacementRange: NSRange(location: r.location, length: 1))
          return
        }
      }
    }
    super.mouseDown(with: event)
  }
  override func keyDown(with event: NSEvent) {
    if richFormattingEnabled, event.modifierFlags.contains(.command),
      !event.modifierFlags.contains(.option), !event.modifierFlags.contains(.control)
    {
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "b":
        wrapSelection("**")
        return
      case "i":
        wrapSelection("*")
        return
      case "x" where event.modifierFlags.contains(.shift):
        wrapSelection("~~")
        return
      default: break
      }
    }
    if let result = pending,
      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
    {
      if [36, 76, 49, 48].contains(Int(event.keyCode)) {
        insertText(" " + result, replacementRange: selectedRange())
        needsDisplay = true
        return
      }
      if event.keyCode == 53 {
        dismissed = "\(selectedRange().location):\(string)"
        needsDisplay = true
        return
      }
    }
    if richFormattingEnabled, [36, 76].contains(Int(event.keyCode)),
      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
      continueList()
    {
      return
    }
    dismissed = nil
    super.keyDown(with: event)
    needsDisplay = true
  }
  func layoutManager(
    _ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int
  ) -> Bool {
    !formulaDisplays.contains { charIndex > $0.range.location && charIndex < NSMaxRange($0.range) }
  }
  private func drawFormulaDisplays(_ dirtyRect: NSRect) {
    guard let lm = layoutManager, textContainer != nil, !formulaDisplays.isEmpty else { return }
    let origin = textContainerOrigin
    for item in formulaDisplays {
      guard item.range.location != NSNotFound, NSMaxRange(item.range) <= (string as NSString).length
      else { continue }
      let glyphs = lm.glyphRange(forCharacterRange: item.range, actualCharacterRange: nil)
      guard glyphs.length > 0, glyphs.location < lm.numberOfGlyphs else { continue }
      var effective = NSRange()
      let line = lm.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &effective)
      let x = origin.x + line.minX + lm.location(forGlyphAt: glyphs.location).x
      // The paragraph reserves the full height of nested fractions and radicals.
      let baseline = origin.y + line.midY + (item.box.ascent - item.box.descent) / 2
      let frame = NSRect(
        x: x, y: baseline - item.box.ascent, width: item.box.width + 2, height: item.box.height + 2)
      guard frame.intersects(dirtyRect) else { continue }
      if NSMaxRange(glyphs) <= NSMaxRange(effective) {
        item.box.render(NSPoint(x: x, y: baseline))
      } else {
        // In an unusually narrow viewport, show the raw formula rather than clipping a stacked one.
        let raw = (string as NSString).substring(with: item.range)
        let fallback = FormulaBox.text(raw, size: 10, color: NSColor.labelColor)
        fallback.render(NSPoint(x: x, y: origin.y + line.midY + 4))
      }
    }
  }
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    drawFormulaDisplays(dirtyRect)
    guard window?.firstResponder === self, let result = pending, let window, let font else {
      return
    }
    let caret = firstRect(
      forCharacterRange: NSRange(location: selectedRange().location, length: 0), actualRange: nil)
    guard caret.height > 0 else { return }
    let rect = convert(window.convertFromScreen(caret), from: nil)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.66),
    ]
    let value = " " + result as NSString
    let size = value.size(withAttributes: attributes)
    var origin = NSPoint(x: rect.minX + 2, y: rect.minY)
    if let match = formulaDisplays.last(where: {
      NSMaxRange($0.range) == selectedRange().location
        && NSMaxRange($0.range) <= (string as NSString).length
    }), let lm = layoutManager {
      let g = lm.glyphRange(forCharacterRange: match.range, actualCharacterRange: nil)
      if g.length > 0, g.location < lm.numberOfGlyphs {
        let line = lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
        let x = textContainerOrigin.x + line.minX + lm.location(forGlyphAt: g.location).x
        let base = textContainerOrigin.y + line.midY + (match.box.ascent - match.box.descent) / 2
        origin = NSPoint(x: max(rect.minX, x + match.box.width) + 2, y: base - font.ascender)
      }
    }
    if origin.x + size.width > bounds.maxX - 6 {
      origin.x = textContainerOrigin.x + 5
      origin.y = rect.maxY
    }
    if origin.y >= visibleRect.minY - size.height && origin.y <= visibleRect.maxY {
      value.draw(at: origin, withAttributes: attributes)
    }
  }
}
final class MathNoteScrollView: NSScrollView {
  private var lastViewport = NSSize.zero
  private var adjusting = false
  override func layout() {
    let oldOrigin = contentView.bounds.origin
    super.layout()
    guard !adjusting, let text = documentView as? NSTextView else { return }
    let size = contentSize
    guard size.height > 0, size.width > 0, size != lastViewport else { return }
    adjusting = true
    defer { adjusting = false }
    let widthChanged = abs(lastViewport.width - size.width) > 1
    lastViewport = size
    let minSize = NSSize(width: 0, height: size.height)
    if text.minSize != minSize { text.minSize = minSize }
    let newSize = NSSize(width: size.width, height: max(size.height, text.frame.height))
    if text.frame.size != newSize { text.setFrameSize(newSize) }
    let target = NSRect(origin: oldOrigin, size: contentView.bounds.size)
    let constrained = contentView.constrainBoundsRect(target)
    if contentView.bounds.origin != constrained.origin {
      contentView.scroll(to: constrained.origin)
      reflectScrolledClipView(contentView)
    }
    if widthChanged, let editor = text as? InlineMathTextView { editor.scheduleStyleRefresh() }
  }
}
struct MathNoteEditor: NSViewRepresentable {
  @Binding var text: String
  var tools: NoteEditorTools? = nil
  var onLink: ((String) -> Void)? = nil
  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: MathNoteEditor
    init(_ parent: MathNoteEditor) { self.parent = parent }
    func textDidChange(_ notification: Notification) {
      guard let editor = notification.object as? InlineMathTextView else { return }
      if parent.text != editor.string { parent.text = editor.string }
      editor.scheduleStyleRefresh(typed: true)
      editor.needsDisplay = true
    }
    func textViewDidChangeSelection(_ notification: Notification) {
      if let editor = notification.object as? InlineMathTextView {
        editor.scheduleStyleRefresh()
        editor.needsDisplay = true
      }
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
      if let url = link as? URL, url.scheme == "momentum" {
        if url.host == "goal" {
          parent.onLink?("goal")
          return true
        }
        if url.host == "entry" {
          parent.onLink?("entry/" + String(url.path.dropFirst()))
          return true
        }
      }
      return false
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = MathNoteScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.borderType = .noBorder
    // Explicit TextKit 1 stack for predictable caret and ghost rendering.
    let storage = NSTextStorage()
    let layout = NSLayoutManager()
    storage.addLayoutManager(layout)
    let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    container.widthTracksTextView = true
    layout.addTextContainer(container)
    let editor = InlineMathTextView(
      frame: NSRect(x: 0, y: 0, width: 320, height: 220), textContainer: container)
    layout.delegate = editor
    editor.isRichText = false
    editor.allowsUndo = true
    editor.isEditable = true
    editor.isSelectable = true
    editor.drawsBackground = false
    editor.font = NSFont.systemFont(ofSize: 15)
    editor.textColor = NSColor.labelColor
    editor.insertionPointColor = NSColor.labelColor
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.autoresizingMask = [.width]
    editor.minSize = NSSize(width: 0, height: 0)
    editor.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainerInset = NSSize(width: 3, height: 6)
    editor.textContainer?.lineFragmentPadding = 4
    editor.richFormattingEnabled = tools != nil
    editor.string = text
    editor.delegate = context.coordinator
    tools?.editor = editor
    editor.styleMarkdown()
    scroll.documentView = editor
    editor.setAccessibilityLabel(L("Текст заметки. Введите выражение и знак равно для вычисления."))
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let editor = scroll.documentView as? InlineMathTextView else { return }
    tools?.editor = editor
    if editor.string != text {
      let old = editor.selectedRange()
      editor.resetStyleCache()
      editor.string = text
      editor.setSelectedRange(
        NSRange(location: min(old.location, (text as NSString).length), length: 0))
      editor.styleMarkdown()
      editor.needsDisplay = true
    }
  }
}

// Real inline mathematical typography in TextKit. Nothing is serialized as an image or attachment.
struct FormulaBox {
  let width: CGFloat
  let ascent: CGFloat
  let descent: CGFloat
  let render: (NSPoint) -> Void
  var height: CGFloat { ascent + descent }
  static func text(_ string: String, size: CGFloat, color: NSColor) -> FormulaBox {
    let font = NSFont.systemFont(ofSize: size)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let str = string as NSString
    let w = ceil(str.size(withAttributes: attrs).width)
    return FormulaBox(
      width: w, ascent: ceil(font.ascender), descent: ceil(-font.descender + font.leading)
    ) { at in
      str.draw(at: NSPoint(x: at.x, y: at.y - font.ascender), withAttributes: attrs)
    }
  }
  static func horizontal(_ values: [FormulaBox], gap: CGFloat = 0) -> FormulaBox {
    let w = values.reduce(CGFloat.zero) { $0 + $1.width } + gap * CGFloat(max(0, values.count - 1))
    return FormulaBox(
      width: w, ascent: values.map(\.ascent).max() ?? 0, descent: values.map(\.descent).max() ?? 0
    ) { at in
      var x = at.x
      for b in values {
        b.render(NSPoint(x: x, y: at.y))
        x += b.width + gap
      }
    }
  }
  static func build(
    _ formula: MathFormula, size: CGFloat = 15, color: NSColor = NSColor.labelColor, depth: Int = 0
  ) -> FormulaBox {
    let s = max(7, size)
    func t(_ value: String, _ pointSize: CGFloat? = nil) -> FormulaBox {
      text(value, size: pointSize ?? s, color: color)
    }
    func b(_ node: MathFormula, _ pointSize: CGFloat? = nil) -> FormulaBox {
      build(node, size: pointSize ?? s, color: color, depth: depth + 1)
    }
    switch formula {
    case .text(let value): return t(value)
    case .group(let value): return horizontal([t("("), b(value), t(")")])
    case .pair(let op, let lhs, let rhs): return horizontal([b(lhs), t(op), b(rhs)], gap: s * 0.18)
    case .prefix(let op, let rhs): return horizontal([t(op), b(rhs)])
    case .suffix(let lhs, let op):
      return horizontal([b(lhs), t(op)], gap: op.hasPrefix(" ") ? 1 : 0)
    case .function(let name, let rhs): return horizontal([t(name), t("("), b(rhs), t(")")], gap: 1)
    case .power(let base, let exponent), .subscripted(let base, let exponent):
      let l = b(base)
      let r = b(exponent, s * 0.72)
      let isSub: Bool
      if case .subscripted = formula { isSub = true } else { isSub = false }
      let dy = isSub ? max(4, l.descent + s * 0.12) : -max(s * 0.43, l.ascent * 0.52)
      return FormulaBox(
        width: l.width + r.width + 0.6, ascent: max(l.ascent, r.ascent - dy),
        descent: max(l.descent, r.descent + dy)
      ) { at in
        l.render(at)
        r.render(NSPoint(x: at.x + l.width + 0.6, y: at.y + dy))
      }
    case .fraction(let numerator, let denominator):
      // Parentheses used to delimit a fraction are not printed as extra parentheses.
      func ungroup(_ node: MathFormula) -> MathFormula {
        if case .group(let value) = node { return value }
        return node
      }
      let n = b(ungroup(numerator), s * 0.83)
      let d = b(ungroup(denominator), s * 0.83)
      let width = max(n.width, d.width) + max(5, s * 0.32)
      let axis = -s * 0.26
      let padding = max(2, s * 0.14)
      let ny = axis - padding - n.descent
      let dy = axis + padding + d.ascent
      return FormulaBox(width: width, ascent: n.ascent - ny, descent: max(0, dy + d.descent)) {
        at in
        n.render(NSPoint(x: at.x + (width - n.width) / 2, y: at.y + ny))
        d.render(NSPoint(x: at.x + (width - d.width) / 2, y: at.y + dy))
        color.withAlphaComponent(0.94).setStroke()
        let path = NSBezierPath()
        path.lineWidth = max(0.7, s / 16)
        path.move(to: NSPoint(x: at.x + 1, y: at.y + axis))
        path.line(to: NSPoint(x: at.x + width - 1, y: at.y + axis))
        path.stroke()
      }
    case .root(let index, let value):
      let inner: MathFormula
      if case .group(let group) = value { inner = group } else { inner = value }
      let r = b(inner)
      let lead = s * 0.77
      let top = -r.ascent - 2.0
      let bottom = max(r.descent, s * 0.15)
      return FormulaBox(
        width: lead + r.width + 2, ascent: max(r.ascent + 3, s), descent: max(r.descent, bottom)
      ) { at in
        let y = at.y
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = max(0.85, s / 15)
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: at.x + 0.5, y: y - s * 0.27))
        path.line(to: NSPoint(x: at.x + s * 0.18, y: y - s * 0.34))
        path.line(to: NSPoint(x: at.x + s * 0.38, y: y + bottom - 0.8))
        path.line(to: NSPoint(x: at.x + lead - 0.8, y: y + top))
        path.line(to: NSPoint(x: at.x + lead + r.width + 1, y: y + top))
        path.stroke()
        if let index { t(index, s * 0.55).render(NSPoint(x: at.x - 1, y: y - s * 0.43)) }
        r.render(NSPoint(x: at.x + lead, y: y))
      }
    }
  }
}
struct InlineFormulaDisplay {
  let range: NSRange
  let box: FormulaBox
}
