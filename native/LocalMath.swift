import Foundation

// Small deterministic expression parser. No interpreter, scripting, network or AI.
enum LocalMath {
  enum Failure: Error { case invalid, divisionByZero, overflow }
  private struct Parser {
    var chars: [Character]
    var pos = 0
    mutating func take(_ c: Character) -> Bool {
      if pos < chars.count && chars[pos] == c {
        pos += 1
        return true
      }
      return false
    }
    mutating func expression(_ depth: Int = 0) throws -> Double {
      guard depth < 40 else { throw Failure.invalid }
      var value = try term(depth)
      while true {
        if take("+") {
          value += try term(depth)
        } else if take("-") {
          value -= try term(depth)
        } else {
          return value
        }
      }
    }
    mutating func term(_ depth: Int) throws -> Double {
      var value = try unary(depth)
      while true {
        if take("*") {
          value *= try unary(depth)
        } else if take("/") {
          let divisor = try unary(depth)
          guard divisor != 0 else { throw Failure.divisionByZero }
          value /= divisor
        } else {
          return value
        }
      }
    }
    mutating func unary(_ depth: Int) throws -> Double {
      guard depth < 40 else { throw Failure.invalid }
      if take("+") { return try unary(depth + 1) }
      if take("-") { return -(try unary(depth + 1)) }
      var value = try primary(depth)
      if take("^") { value = pow(value, try unary(depth + 1)) }
      return value
    }
    func nextIsEuler() -> Bool {
      pos < chars.count && chars[pos] == "e" && (pos + 1 == chars.count || !chars[pos + 1].isLetter)
    }
    mutating func primary(_ depth: Int) throws -> Double {
      guard depth < 40 else { throw Failure.invalid }
      var value: Double
      if take("(") {
        value = try expression(depth + 1)
        guard take(")") else { throw Failure.invalid }
      } else if take("√") {
        value = sqrt(try primary(depth + 1))
      } else if take("∛") {
        value = cbrt(try primary(depth + 1))
      } else if take("π") {
        value = Double.pi
      } else if nextIsEuler() {
        pos += 1
        value = exp(1)
      } else {
        var function: String? = nil
        for name in ["sqrt", "cbrt", "sin", "cos", "tan", "log", "ln", "abs", "exp"] {
          let prefix = Array(name + "(")
          if Array(chars.dropFirst(pos).prefix(prefix.count)) == prefix {
            pos += prefix.count
            function = name
            break
          }
        }
        if let function {
          let arg = try expression(depth + 1)
          guard take(")") else { throw Failure.invalid }
          switch function {
          case "sqrt": value = sqrt(arg)
          case "cbrt": value = cbrt(arg)
          case "sin": value = sin(arg)
          case "cos": value = cos(arg)
          case "tan": value = tan(arg)
          case "log": value = log10(arg)
          case "ln": value = log(arg)
          case "abs": value = abs(arg)
          default: value = exp(arg)
          }
        } else {
          let begin = pos
          var dots = 0
          while pos < chars.count {
            if chars[pos] == "." {
              dots += 1
              if dots > 1 { throw Failure.invalid }
              pos += 1
            } else if chars[pos].isASCII && chars[pos].isNumber {
              pos += 1
            } else {
              break
            }
          }
          guard begin != pos, let number = Double(String(chars[begin..<pos])) else {
            throw Failure.invalid
          }
          value = number
        }
      }
      if take("%") { value /= 100 }
      return value
    }
  }
  static func evaluate(_ raw: String) throws -> Double {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasSuffix("=") { text.removeLast() }
    guard !text.isEmpty, text.count <= 200 else { throw Failure.invalid }
    let normalized = text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(
      of: "÷", with: "/"
    )
    .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "·", with: "*")
    .replacingOccurrences(
      of: "(?<=[0-9)])\\s*[xX]\\s*(?=[0-9(])", with: "*", options: .regularExpression
    )
    .replacingOccurrences(of: "pi", with: "π")
    .replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
    var parser = Parser(chars: Array(normalized))
    let value = try parser.expression()
    guard parser.pos == parser.chars.count else { throw Failure.invalid }
    guard value.isFinite && abs(value) <= 1e15 else { throw Failure.overflow }
    return abs(value) < 1e-12 ? 0 : value
  }
  static func format(_ value: Double, comma: Bool = false) -> String {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.numberStyle = .decimal
    f.usesGroupingSeparator = false
    f.minimumFractionDigits = 0
    f.maximumFractionDigits = 10
    let result = f.string(from: NSNumber(value: value)) ?? String(value)
    return comma ? result.replacingOccurrences(of: ".", with: ",") : result
  }
  // Keep the editable expression intact (including the caret). Only its display changes.
  struct PowerNotation {
    let marker: NSRange
    let exponent: NSRange
  }
  private static let powerPattern = try! NSRegularExpression(
    pattern:
      #"(?:(?<![\p{L}\d_./^])(?:\d+(?:[.,]\d+)?|[A-Za-z])|\))([\t ]*\^[\t ]*)([+\-−]?(?:\d+(?:[.,]\d+)?|\([0-9.,+\-−*/×÷%· \t]+\)))(?![\p{L}\d_.^])"#
  )
  private static let literalPattern = try! NSRegularExpression(
    pattern: #"`[^`\n]*`|\[[^\]\n]*\]\([^\n)]*\)|https?://[^\s]+"#)
  static func powerNotations(in text: String) -> [PowerNotation] {
    let all = NSRange(location: 0, length: (text as NSString).length)
    guard all.length > 0, all.length <= 150_000 else { return [] }
    let literals = literalPattern.matches(in: text, range: all).map(\.range)
    return powerPattern.matches(in: text, range: all).compactMap { m in
      guard !literals.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else {
        return nil
      }
      let exponent = (text as NSString).substring(with: m.range(at: 2))
      guard (try? evaluate(exponent)) != nil else { return nil }
      return PowerNotation(marker: m.range(at: 1), exponent: m.range(at: 2))
    }
  }
  static func noteSuggestion(text: String, selection: NSRange) -> String? {
    let source = text as NSString
    guard selection.length == 0, selection.location <= source.length,
      selection.location != NSNotFound
    else { return nil }
    let before = source.substring(to: selection.location)
    let after =
      source.substring(from: selection.location).components(separatedBy: .newlines).first ?? ""
    guard after.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    let line = before.components(separatedBy: .newlines).last ?? ""
    guard line.hasSuffix("=") else { return nil }
    if let match = MathFormula.matches(line).last,
      NSMaxRange(match.range) == (line as NSString).length
    {
      let expression = (line as NSString).substring(with: match.range)
      if let value = try? evaluate(expression) {
        return format(value, comma: expression.contains(","))
      }
    }
    let tail = String(
      line.dropLast().reversed().prefix(while: {
        $0.isWhitespace || ($0.isASCII && $0.isNumber) || ".(),+-−*×/÷xX^%·".contains($0)
      }).reversed()
    ).trimmingCharacters(in: .whitespaces)
    let expr = tail + "="
    guard expr.dropLast().contains(where: { "+-−*×/÷xX^%·".contains($0) }),
      let value = try? evaluate(expr)
    else { return nil }
    return format(value, comma: expr.contains(","))
  }
}

// Calendar-based plan. Payments happen on a chosen day of each calendar month
// (clamped to the last day for shorter months), including today if applicable.
struct SavingsProjection {
  let remaining: Double
  let contributions: Int
  let days: Int
  let requiredMonthly: Double
  let weekly: Double
  let disposable: Double
  let shortfall: Double
  let nextPayment: Date?
  init(
    target: Double, saved: Double, salary: Double, expenses: Double, deadline: Date, payDay: Int,
    now: Date = Date(), calendar: Calendar = .current
  ) {
    let today = calendar.startOfDay(for: now)
    let end = calendar.startOfDay(for: deadline)
    remaining = max(0, target - saved)
    days = max(0, calendar.dateComponents([.day], from: today, to: end).day ?? 0)
    var count = 0
    var next: Date?
    if end >= today,
      let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today))
    {
      for i in 0..<1200 {
        guard let month = calendar.date(byAdding: .month, value: i, to: monthStart), month <= end,
          let range = calendar.range(of: .day, in: .month, for: month),
          let payment = calendar.date(
            byAdding: .day, value: min(max(1, payDay), range.count) - 1, to: month)
        else { break }
        if payment >= today && payment <= end {
          count += 1
          if next == nil { next = payment }
        }
      }
    }
    contributions = count
    nextPayment = next
    requiredMonthly = ceil((remaining / Double(max(1, count))) * 100 - 0.0000001) / 100
    weekly = ceil((remaining / max(1, Double(days) / 7)) * 100 - 0.0000001) / 100
    disposable = salary - expenses
    shortfall = max(0, requiredMonthly - disposable)
  }
  static func amount(_ raw: String) -> Double? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return 0 }
    let clean = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(
      of: "\u{00a0}", with: ""
    ).replacingOccurrences(of: ",", with: ".")
    guard clean.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }), let v = Double(clean),
      v.isFinite, v >= 0, v <= 1e12
    else { return nil }
    return v
  }
}

// Local, deterministic expression tree for visual typesetting. Source stays plain text.
indirect enum MathFormula {
  case text(String)
  case group(MathFormula)
  case pair(String, MathFormula, MathFormula)
  case fraction(MathFormula, MathFormula)
  case power(MathFormula, MathFormula)
  case subscripted(MathFormula, MathFormula)
  case root(String?, MathFormula)
  case prefix(String, MathFormula)
  case suffix(MathFormula, String)
  case function(String, MathFormula)

  private struct Reader {
    var chars: [Character]
    var pos = 0
    var next: Character? { pos < chars.count ? chars[pos] : nil }
    mutating func take(_ c: Character) -> Bool {
      guard next == c else { return false }
      pos += 1
      return true
    }
    mutating func relation(_ depth: Int = 0) throws -> MathFormula {
      var node = try sum(depth)
      while let op = next, "=<>≤≥≠".contains(op) {
        pos += 1
        // The unfinished equation remains usable for the existing ghost result.
        if pos == chars.count && op == "=" { return .suffix(node, " =") }
        node = .pair(String(op), node, try sum(depth))
      }
      return node
    }
    mutating func sum(_ depth: Int) throws -> MathFormula {
      var node = try term(depth)
      while let op = next, "+−-±".contains(op) {
        pos += 1
        node = .pair(op == "-" ? "−" : String(op), node, try term(depth))
      }
      return node
    }
    mutating func term(_ depth: Int) throws -> MathFormula {
      var node = try unary(depth)
      while let op = next, "*/×÷·xX∕".contains(op) {
        pos += 1
        let rhs = try unary(depth)
        node =
          op == "/"
          ? .fraction(node, rhs) : .pair(op == "∕" ? "/" : op == "÷" ? "÷" : "×", node, rhs)
      }
      return node
    }
    mutating func unary(_ depth: Int) throws -> MathFormula {
      guard depth < 24 else { throw LocalMath.Failure.invalid }
      if let op = next, "+−-±".contains(op) {
        pos += 1
        return .prefix(op == "-" ? "−" : String(op), try unary(depth + 1))
      }
      var node = try atom(depth)
      if take("_") { node = .subscripted(node, try atom(depth + 1)) }
      if take("^") { node = .power(node, try unary(depth + 1)) }
      while let op = next, "%!".contains(op) {
        pos += 1
        node = .suffix(node, String(op))
      }
      return node
    }
    mutating func atom(_ depth: Int) throws -> MathFormula {
      guard depth < 24, let c = next else { throw LocalMath.Failure.invalid }
      if take("(") {
        let value = try relation(depth + 1)
        guard take(")") else { throw LocalMath.Failure.invalid }
        return .group(value)
      }
      if take("√") { return .root(nil, try atom(depth + 1)) }
      if take("∛") { return .root("3", try atom(depth + 1)) }
      if c.isASCII && (c.isNumber || c == "." || c == ",") {
        let start = pos
        var decimal = false
        while let digit = next {
          if digit.isASCII && digit.isNumber {
            pos += 1
          } else if (digit == "." || digit == ",") && !decimal {
            decimal = true
            pos += 1
          } else {
            break
          }
        }
        let s = String(chars[start..<pos])
        guard Double(s.replacingOccurrences(of: ",", with: ".")) != nil else {
          throw LocalMath.Failure.invalid
        }
        return .text(s)
      }
      let rest = String(chars[pos...])
      for name in ["sqrt", "cbrt", "sin", "cos", "tan", "log", "ln", "abs", "exp"]
      where rest.hasPrefix(name + "(") {
        pos += name.count + 1
        let arg = try relation(depth + 1)
        guard take(")") else { throw LocalMath.Failure.invalid }
        if name == "sqrt" || name == "cbrt" { return .root(name == "cbrt" ? "3" : nil, arg) }
        return .function(name, arg)
      }
      if rest.hasPrefix("pi") {
        pos += 2
        return .text("π")
      }
      if c.isLetter && (c.isASCII || "πθφλμΔαβγ".contains(c)) {
        pos += 1
        return .text(String(c))
      }
      throw LocalMath.Failure.invalid
    }
  }
  static func parse(_ raw: String) -> MathFormula? {
    let compact = raw.replacingOccurrences(
      of: #"[ \t]+/[ \t]+"#, with: "∕", options: .regularExpression
    ).filter { !$0.isWhitespace }
    guard !compact.isEmpty, compact.count <= 160 else { return nil }
    var reader = Reader(
      chars: Array(
        compact.replacingOccurrences(of: "<=", with: "≤").replacingOccurrences(of: ">=", with: "≥")
          .replacingOccurrences(of: "!=", with: "≠")))
    guard let value = try? reader.relation(), reader.pos == reader.chars.count else { return nil }
    return value
  }
  struct Match {
    let range: NSRange
    let formula: MathFormula
  }
  private static let candidates = try! NSRegularExpression(
    pattern:
      #"(?<![\p{L}\d_./])(?:[0-9]+(?:[.,][0-9]+)?|sqrt|cbrt|sin|cos|tan|log|ln|abs|exp|pi|[A-Za-zπθφλμΔαβγ](?!\p{L})|[()√∛+−±*×÷·/^_=%!<>≤≥≠-])(?:[ \t]*(?:[0-9]+(?:[.,][0-9]+)?|sqrt|cbrt|sin|cos|tan|log|ln|abs|exp|pi|[A-Za-zπθφλμΔαβγ](?!\p{L})|[()√∛+−±*×÷·/^_=%!<>≤≥≠-]))*(?![\p{L}\d_./])"#
  )
  private static let exclusions = try! NSRegularExpression(
    pattern:
      #"`[^`\n]*`|\[[^\]\n]*\]\([^\n)]*\)|(?:https?://|file://|www\.)[^\s]+|(?<!\d)\d{1,4}[-/]\d{1,2}[-/]\d{1,4}(?![\d/=-])"#
  )
  static func matches(_ text: String) -> [Match] {
    let ns = text as NSString
    let all = NSRange(location: 0, length: ns.length)
    guard all.length > 0, all.length <= 150_000 else { return [] }
    let protected = exclusions.matches(in: text, range: all).map(\.range)
    return candidates.matches(in: text, range: all).compactMap { m in
      guard m.range.length <= 160,
        !protected.contains(where: { NSIntersectionRange($0, m.range).length > 0 })
      else { return nil }
      let raw = ns.substring(with: m.range)
      guard
        raw.contains(where: { "^_*/×÷·√∛+-−±=<>≤≥≠%".contains($0) }) || raw.hasPrefix("sqrt(")
          || raw.hasPrefix("cbrt(") || raw.hasPrefix("sin(") || raw.hasPrefix("cos(")
          || raw.hasPrefix("tan(") || raw.hasPrefix("log(") || raw.hasPrefix("ln("),
        // Don't reformat dates/serial numbers written with hyphens unless clearly math.
        !(raw.range(of: #"^\d{1,4}-\d{1,4}$"#, options: .regularExpression) != nil),
        let formula = parse(raw)
      else { return nil }
      return Match(range: m.range, formula: formula)
    }
  }
}
