import AppKit
import SwiftUI

enum NoteFormat { case bold, italic, strike, bullet, number, checklist, undo, redo }
@MainActor final class NoteEditorTools: ObservableObject {
  weak var editor: InlineMathTextView?
  func perform(_ format: NoteFormat) {
    guard let editor else { return }
    editor.window?.makeFirstResponder(editor)
    switch format {
    case .bold: editor.wrapSelection("**")
    case .italic: editor.wrapSelection("*")
    case .strike: editor.wrapSelection("~~")
    case .bullet: editor.makeList("• ")
    case .number: editor.makeList("1. ")
    case .checklist: editor.makeList("☐ ")
    case .undo: editor.undoManager?.undo()
    case .redo: editor.undoManager?.redo()
    }
  }
  func insertLink(_ title: String, target: String) {
    guard let editor else { return }
    editor.window?.makeFirstResponder(editor)
    let cleaned = title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(
      of: "]", with: ")"
    ).replacingOccurrences(of: "\n", with: " ")
    editor.insertText(
      "[\(cleaned)](momentum://\(target))", replacementRange: editor.selectedRange())
  }
}
extension InlineMathTextView {
  func wrapSelection(_ marker: String) {
    let range = selectedRange()
    let ns = string as NSString
    let m = (marker as NSString).length
    guard range.location <= ns.length, NSMaxRange(range) <= ns.length else { return }
    if range.location >= m, NSMaxRange(range) + m <= ns.length,
      ns.substring(with: NSRange(location: range.location - m, length: m)) == marker,
      ns.substring(with: NSRange(location: NSMaxRange(range), length: m)) == marker
    {
      let value = ns.substring(with: range)
      insertText(
        value, replacementRange: NSRange(location: range.location - m, length: range.length + 2 * m)
      )
      setSelectedRange(NSRange(location: range.location - m, length: range.length))
      return
    }
    let value = ns.substring(with: range)
    insertText(marker + value + marker, replacementRange: range)
    setSelectedRange(NSRange(location: range.location + m, length: range.length))
  }
  func makeList(_ prefix: String) {
    let source = string as NSString
    let selection = selectedRange()
    let lines = source.lineRange(for: selection)
    let original = source.substring(with: lines)
    let finalNewline = original.hasSuffix("\n")
    var parts = original.components(separatedBy: "\n")
    if finalNewline { parts.removeLast() }
    let rx = try! NSRegularExpression(pattern: "^(?:[•☐☑] |[0-9]+\\. )")
    let matched = parts.allSatisfy { line in
      if let r = rx.firstMatch(
        in: line, range: NSRange(location: 0, length: (line as NSString).length))
      {
        return (line as NSString).substring(with: r.range) == prefix
          || (prefix == "1. " && line.range(of: "^[0-9]+\\. ", options: .regularExpression) != nil)
      }
      return false
    }
    let transformed =
      parts.enumerated().map { i, line -> String in
        let bare = rx.stringByReplacingMatches(
          in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: ""
        )
        return matched ? bare : (prefix == "1. " ? "\(i+1). " : prefix) + bare
      }.joined(separator: "\n") + (finalNewline ? "\n" : "")
    insertText(transformed, replacementRange: lines)
    if selection.length == 0 {
      setSelectedRange(
        NSRange(
          location: max(
            lines.location,
            lines.location + (transformed as NSString).length - (finalNewline ? 1 : 0)), length: 0))
    }
  }
  func continueList() -> Bool {
    let ns = string as NSString
    let sel = selectedRange()
    guard sel.length == 0, sel.location <= ns.length else { return false }
    let r = ns.lineRange(for: sel)
    let line = ns.substring(with: r).trimmingCharacters(in: .newlines)
    guard sel.location == r.location + (line as NSString).length,
      let prefixRange = line.range(of: "^(?:[•☐☑] |[0-9]+\\. )", options: .regularExpression)
    else { return false }
    let prefix = String(line[prefixRange])
    let rest = String(line[prefixRange.upperBound...])
    if rest.trimmingCharacters(in: .whitespaces).isEmpty {
      insertText(
        "", replacementRange: NSRange(location: r.location, length: (prefix as NSString).length))
      return true
    }
    var next = prefix
    if prefix == "☑ " { next = "☐ " }
    if prefix.hasSuffix(". "), let n = Int(prefix.dropLast(2)) { next = "\(min(999999,n+1)). " }
    insertText("\n" + next, replacementRange: sel)
    return true
  }
  func styleMarkdown() {
    guard richFormattingEnabled, let actual = textStorage else { return }
    let text = string
    let ns = text as NSString
    let len = ns.length
    guard len > 0, len <= 150_000 else {
      formulaDisplays = []
      lastStyledText = nil
      return
    }
    let base = NSFont.systemFont(ofSize: 15)
    let bold = NSFont.systemFont(ofSize: 15, weight: .semibold)
    let italic = NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
    let all = NSRange(location: 0, length: len)
    let selected = selectedRange()
    let line = ns.lineRange(for: NSRange(location: min(selected.location, len), length: 0))
    let mathMatches = MathFormula.matches(text)
    let interior = mathMatches.filter { m in
      (selected.length == 0 && selected.location > m.range.location
        && selected.location < NSMaxRange(m.range))
        || NSIntersectionRange(selected, m.range).length > 0
    }.map(\.range.location)
    let width = textContainer?.size.width ?? 320
    guard
      lastStyledText != text || lastStyledLine != line.location || lastStyledInterior != interior
        || abs(lastStyleWidth - width) > 1
    else { return }
    lastStyledText = text
    lastStyledLine = line.location
    lastStyledInterior = interior
    lastStyleWidth = width
    styleApplyCount += 1
    // Build an attribute snapshot off-screen, then apply changed runs only.
    // This avoids invalidating the entire NSTextStorage and every paragraph.
    let storage = NSMutableAttributedString(
      string: text, attributes: [.font: base, .foregroundColor: NSColor.labelColor])
    var newDisplays: [InlineFormulaDisplay] = []
    let oldOrigin = enclosingScrollView?.contentView.bounds.origin
    func marker(_ r: NSRange) {
      guard r.length > 0, NSMaxRange(r) <= len else { return }
      if NSIntersectionRange(r, line).length > 0 {
        storage.addAttributes(
          [.foregroundColor: NSColor.tertiaryLabelColor, .font: NSFont.systemFont(ofSize: 11)],
          range: r)
      } else {
        storage.addAttributes(
          [.foregroundColor: NSColor.clear, .font: NSFont.systemFont(ofSize: 0.1)], range: r)
      }
    }
    func matches(_ pattern: String, _ apply: (NSTextCheckingResult) -> Void) {
      if let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) {
        for m in regex.matches(in: text, range: all) { apply(m) }
      }
    }
    matches("(?<!\\*)\\*\\*([^*\\n]+)\\*\\*(?!\\*)") { m in
      let r = m.range(at: 1)
      storage.addAttribute(.font, value: bold, range: r)
      marker(NSRange(location: m.range.location, length: 2))
      marker(NSRange(location: NSMaxRange(r), length: 2))
    }
    matches("(?<!\\*)\\*([^*\\n]+)\\*(?!\\*)") { m in
      let r = m.range(at: 1)
      let left =
        m.range.location > 0
        ? ns.substring(with: NSRange(location: m.range.location - 1, length: 1)) : ""
      let right =
        NSMaxRange(m.range) < len
        ? ns.substring(with: NSRange(location: NSMaxRange(m.range), length: 1)) : ""
      if left.range(of: "[0-9)]", options: .regularExpression) != nil
        && right.range(of: "[0-9(]", options: .regularExpression) != nil
        && (try? LocalMath.evaluate(ns.substring(with: r))) != nil
      {
        return
      }
      storage.addAttribute(.font, value: italic, range: r)
      marker(NSRange(location: m.range.location, length: 1))
      marker(NSRange(location: NSMaxRange(r), length: 1))
    }
    matches("~~([^~\\n]+)~~") { m in
      let r = m.range(at: 1)
      storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
      marker(NSRange(location: m.range.location, length: 2))
      marker(NSRange(location: NSMaxRange(r), length: 2))
    }
    matches("^☑ [^\\n]+") { m in
      storage.addAttributes(
        [
          .strikethroughStyle: NSUnderlineStyle.single.rawValue,
          .foregroundColor: NSColor.secondaryLabelColor,
        ], range: m.range)
      storage.removeAttribute(
        .strikethroughStyle, range: NSRange(location: m.range.location, length: 1))
    }
    matches("\\[([^\\]\\n]+)\\]\\((momentum://(?:entry/[a-zA-Z0-9-]+|goal))\\)") { m in
      let label = m.range(at: 1)
      guard let url = URL(string: ns.substring(with: m.range(at: 2))) else { return }
      storage.addAttributes(
        [
          .link: url, .foregroundColor: momentumThemeNSColor("B3D4BA", "236A48"),
          .underlineStyle: NSUnderlineStyle.single.rawValue,
        ], range: label)
      marker(NSRange(location: m.range.location, length: 1))
      marker(NSRange(location: NSMaxRange(label), length: NSMaxRange(m.range) - NSMaxRange(label)))
    }
    // Math is a visual projection: actual plain text, selection, autosave and undo are unchanged.
    var lineHeights: [Int: (NSRange, CGFloat)] = [:]
    for match in mathMatches {
      let start = match.range.location
      let end = NSMaxRange(match.range)
      let inside = selected.length == 0 && selected.location > start && selected.location < end
      let color =
        (storage.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor)
        ?? .labelColor
      guard color != NSColor.clear else { continue }
      let box = FormulaBox.build(match.formula, color: color)
      guard box.width < max(40, width - 20), box.height < 180 else { continue }
      let paragraph = ns.paragraphRange(for: match.range)
      let target = max(23, box.height + 7)
      lineHeights[paragraph.location] = (
        paragraph, max(target, lineHeights[paragraph.location]?.1 ?? 0)
      )
      // Retain the same line height when the source is being edited.
      guard !inside, NSIntersectionRange(selected, match.range).length == 0 else { continue }
      newDisplays.append(InlineFormulaDisplay(range: match.range, box: box))
      let perCharacter = (box.width + 2) / CGFloat(max(1, match.range.length - 1))
      storage.addAttributes(
        [
          .font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear,
          .kern: perCharacter, .ligature: 0,
        ], range: match.range)
    }
    for (_, value) in lineHeights {
      let paragraph = NSMutableParagraphStyle()
      paragraph.minimumLineHeight = value.1
      storage.addAttribute(.paragraphStyle, value: paragraph, range: value.0)
      // Center ordinary words on the math axis, instead of leaving them at the denominator baseline.
      let shift = max(0, (value.1 - 20) / 2)
      if shift > 0 {
        var cursor = value.0.location
        for item in newDisplays.filter({ NSIntersectionRange($0.range, value.0).length > 0 })
          .sorted(by: { $0.range.location < $1.range.location })
        {
          if item.range.location > cursor {
            storage.addAttribute(
              .baselineOffset, value: shift,
              range: NSRange(location: cursor, length: item.range.location - cursor))
          }
          cursor = NSMaxRange(item.range)
        }
        let end = NSMaxRange(value.0)
        if cursor < end {
          storage.addAttribute(
            .baselineOffset, value: shift, range: NSRange(location: cursor, length: end - cursor))
        }
      }
    }
    // Keep the previous live superscript behavior for formulas not yet fully parseable.
    for power in LocalMath.powerNotations(in: text) {
      guard
        !mathMatches.contains(where: { NSIntersectionRange($0.range, power.exponent).length > 0 })
      else { continue }
      let exponentFont =
        (storage.attribute(.font, at: power.exponent.location, effectiveRange: nil) as? NSFont)
        ?? base
      storage.addAttributes(
        [.font: NSFontManager.shared.convert(exponentFont, toSize: 11.5), .baselineOffset: 5.0],
        range: power.exponent)
      storage.addAttributes(
        [.font: NSFont.systemFont(ofSize: 0.1), .foregroundColor: NSColor.clear],
        range: power.marker)
    }
    // Avoid attribute churn and recursive delegate notifications for unmodified runs.
    let undo = undoManager
    let wasEnabled = undo?.isUndoRegistrationEnabled ?? false
    if wasEnabled { undo?.disableUndoRegistration() }
    actual.beginEditing()
    storage.enumerateAttributes(in: all) { attrs, range, _ in
      var start = range.location
      while start < NSMaxRange(range) {
        var run = NSRange()
        let old = actual.attributes(at: start, effectiveRange: &run)
        let end = min(NSMaxRange(range), NSMaxRange(run))
        if !(old as NSDictionary).isEqual(attrs as NSDictionary) {
          actual.setAttributes(attrs, range: NSRange(location: start, length: end - start))
        }
        start = end
      }
    }
    formulaDisplays = newDisplays
    actual.endEditing()
    if wasEnabled { undo?.enableUndoRegistration() }
    typingAttributes = [.font: base, .foregroundColor: NSColor.labelColor]
    if let oldOrigin, let scroll = enclosingScrollView {
      let bounds = scroll.contentView.bounds
      let constrained = scroll.contentView.constrainBoundsRect(
        NSRect(origin: oldOrigin, size: bounds.size))
      if abs(bounds.origin.y - constrained.origin.y) > 1 {
        scroll.contentView.scroll(to: constrained.origin)
        scroll.reflectScrolledClipView(scroll.contentView)
      }
    }
    needsDisplay = true
  }
}
struct NotesFormattingBar: View {
  @ObservedObject var tools: NoteEditorTools
  var chooseLink: () -> Void
  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) {
        textButtons
        separator
        listButtons
        separator
        linkButton
        Spacer(minLength: 2)
        historyButtons
      }
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
          textButtons
          separator
          listButtons
          Spacer()
        }
        HStack(spacing: 4) {
          linkButton
          Spacer()
          historyButtons
        }
      }
    }.padding(5).background(uiTone.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
  }
  private var separator: some View {
    Rectangle().fill(hairline).frame(width: 1, height: 20).padding(.horizontal, 3)
  }
  private var textButtons: some View {
    HStack(spacing: 3) {
      button("bold", L("Жирный · ⌘B"), .bold)
      button("italic", L("Курсив · ⌘I"), .italic)
      button("strikethrough", L("Зачёркнутый"), .strike)
    }
  }
  private var listButtons: some View {
    HStack(spacing: 3) {
      button("list.bullet", L("Маркированный список"), .bullet)
      button("list.number", L("Нумерация"), .number)
      button("checklist", L("Чек-лист"), .checklist)
    }
  }
  private var historyButtons: some View {
    HStack(spacing: 3) {
      button("arrow.uturn.backward", L("Отменить"), .undo)
      button("arrow.uturn.forward", L("Повторить"), .redo)
    }
  }
  private var linkButton: some View {
    Button(action: chooseLink) { Image(systemName: "link").frame(width: 27, height: 27) }
      .buttonStyle(.plain).help(L("Ссылка на запись или цель")).accessibilityLabel(
        L("Внутренняя ссылка"))
  }
  private func button(_ glyph: String, _ help: String, _ action: NoteFormat) -> some View {
    Button {
      tools.perform(action)
    } label: {
      Image(systemName: glyph).font(.system(size: 13, weight: .medium)).frame(width: 27, height: 27)
        .contentShape(Rectangle())
    }.buttonStyle(.plain).help(help).accessibilityLabel(help)
  }
}
struct NoteLinkPicker: View {
  @Environment(\.dismiss) private var dismiss
  let entries: [Entry]
  let choose: (String, String) -> Void
  @State private var query = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      MomentumModalHeader(title: L("Внутренняя ссылка"), close: { dismiss() }, compact: true)
      TextField(L("Найти запись…"), text: $query).textFieldStyle(.roundedBorder)
      Button {
        choose(L("Накопления"), "goal")
      } label: {
        Label(L("Накопления"), systemImage: "target").frame(
          maxWidth: .infinity, alignment: .leading
        ).padding(8)
      }.buttonStyle(.plain)
      Line()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          ForEach(
            entries.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
              .prefix(60)
          ) { e in
            Button {
              choose(e.title, "entry/" + e.id)
            } label: {
              HStack {
                Image(systemName: glyph(e.kind)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                  Text(e.title).lineLimit(2)
                  Text(label(e.kind)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
              }.padding(8).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }.frame(maxHeight: 290)
    }.padding(20).frame(width: 365)
  }
}
