import Foundation
import SwiftUI

// The plan is a calendar calculation, not an opinion about future income.
struct GoalForecast {
  struct Payment: Identifiable {
    let date: Date
    let amount: Double
    let total: Double
    var id: Date { date }
  }
  let target: Double
  let saved: Double
  let income: Double?
  let expenses: Double
  let today: Date
  let deadline: Date
  let dates: [Date]
  var remaining: Double { max(0, target - saved) }
  var progress: Double { target > 0 ? min(1, max(0, saved / target)) : 0 }
  var monthly: Double {
    dates.isEmpty ? remaining : ceil(remaining / Double(dates.count) * 100 - 0.0000001) / 100
  }
  var available: Double? { income.map { $0 - expenses } }
  var freeAfterPayment: Double? { available.map { $0 - monthly } }
  var reachable: Double? { available.map { saved + max(0, $0) * Double(dates.count) } }
  var gap: Double? { reachable.map { max(0, target - $0) } }
  var expired: Bool { deadline < today && remaining > 0 }
  var payments: [Payment] {
    guard remaining > 0, !dates.isEmpty else { return [] }
    var left = remaining
    var total = saved
    return dates.map { d in
      let amount = min(left, monthly)
      left = max(0, left - amount)
      total += amount
      return Payment(date: d, amount: amount, total: total)
    }
  }
  init(
    target: Double, saved: Double, income: Double?, expenses: Double, firstPayment: Date,
    deadline: Date, now: Date = Date(), calendar: Calendar = .current
  ) {
    self.target = target
    self.saved = saved
    self.income = income
    self.expenses = expenses
    let nowDay = calendar.startOfDay(for: now)
    let end = calendar.startOfDay(for: deadline)
    let first = calendar.startOfDay(for: firstPayment)
    today = nowDay
    self.deadline = end
    var results: [Date] = []
    if first <= end, end >= nowDay,
      let firstMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: first))
    {
      let desired = calendar.component(.day, from: first)
      for i in 0..<1200 {
        guard let month = calendar.date(byAdding: .month, value: i, to: firstMonth), month <= end,
          let range = calendar.range(of: .day, in: .month, for: month),
          let day = calendar.date(byAdding: .day, value: min(desired, range.count) - 1, to: month)
        else { break }
        if day >= first && day >= nowDay && day <= end { results.append(day) }
      }
    }
    dates = results
  }
  static func nextPayment(day: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
    let d = calendar.startOfDay(for: now)
    guard let month = calendar.date(from: calendar.dateComponents([.year, .month], from: d)) else {
      return d
    }
    for i in 0...1 {
      if let m = calendar.date(byAdding: .month, value: i, to: month),
        let r = calendar.range(of: .day, in: .month, for: m),
        let next = calendar.date(byAdding: .day, value: min(max(1, day), r.count) - 1, to: m),
        next >= d
      {
        return next
      }
    }
    return d
  }
  static func amount(_ raw: String) -> Double? {
    var v = raw.filter { !$0.isWhitespace && !"€$₴".contains($0) }
    if v.isEmpty { return 0 }
    guard v.count <= 24, v.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," })
    else { return nil }
    let dots = v.filter { $0 == "." }.count
    let commas = v.filter { $0 == "," }.count
    if dots > 0 && commas > 0 {
      let decimal = v.lastIndex(of: ".")! > v.lastIndex(of: ",")! ? "." : ","
      let grouping = decimal == "." ? "," : "."
      let parts = v.components(separatedBy: decimal)
      guard parts.count == 2, parts[1].count <= 2, !parts[1].isEmpty else { return nil }
      let groups = parts[0].components(separatedBy: grouping)
      guard validGroups(groups) else { return nil }
      v = groups.joined() + "." + parts[1]
    } else if dots + commas > 0 {
      let sep = dots > 0 ? "." : ","
      let parts = v.components(separatedBy: sep)
      if parts.count > 2
        || (parts.count == 2 && parts[1].count == 3 && !parts[0].isEmpty && parts[0] != "0")
      {
        guard validGroups(parts) else { return nil }
        v = parts.joined()
      } else {
        guard parts.count == 2, parts[1].count <= 2 else { return nil }
        v = (parts[0].isEmpty ? "0" : parts[0]) + "." + parts[1]
      }
    }
    guard let result = Double(v), result.isFinite, result >= 0, result <= 1e12 else { return nil }
    return (result * 100).rounded() / 100
  }
  private static func validGroups(_ parts: [String]) -> Bool {
    guard let first = parts.first, !first.isEmpty, first.count <= 3, parts.count > 1 else {
      return false
    }
    return parts.dropFirst().allSatisfy { $0.count == 3 }
  }
}
struct SavingsGoalWorkspace: View {
  // Reuse every former setting so a plan created in 0.9.11 isn't lost.
  @AppStorage("momentum.savings.name") private var name = ""
  @AppStorage("momentum.savings.target") private var target = ""
  @AppStorage("momentum.savings.saved") private var saved = "0"
  @AppStorage("momentum.savings.salary") private var income = ""
  @AppStorage("momentum.savings.expenses") private var expenses = "0"
  @AppStorage("momentum.savings.currency") private var currency = "EUR"
  @AppStorage("momentum.savings.payDay") private var previousPayDay = 1
  @AppStorage("momentum.savings.deadline") private var deadline =
    Calendar.current.date(byAdding: .month, value: 6, to: Date())?.timeIntervalSince1970
    ?? Date().timeIntervalSince1970
  @AppStorage("momentum.savings.firstPayment.v2") private var firstPayment: Double = 0
  @State private var showSchedule = false
  let onCreateNote: (String, String) -> Void
  var creating = false
  private var targetDate: Binding<Date> {
    Binding(
      get: { Date(timeIntervalSince1970: deadline) }, set: { deadline = $0.timeIntervalSince1970 })
  }
  private var firstDate: Binding<Date> {
    Binding(
      get: {
        firstPayment > 0
          ? Date(timeIntervalSince1970: firstPayment)
          : GoalForecast.nextPayment(day: previousPayDay)
      }, set: { firstPayment = $0.timeIntervalSince1970 })
  }
  private var symbol: String { currency == "USD" ? "$" : currency == "UAH" ? "₴" : "€" }
  private var forecast: GoalForecast? {
    guard let t = GoalForecast.amount(target), t > 0, let s = GoalForecast.amount(saved),
      let e = GoalForecast.amount(expenses)
    else { return nil }
    let i: Double?
    if income.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      i = nil
    } else {
      guard let x = GoalForecast.amount(income) else { return nil }
      i = x
    }
    return GoalForecast(
      target: t, saved: s, income: i, expenses: e, firstPayment: firstDate.wrappedValue,
      deadline: targetDate.wrappedValue)
  }
  private func money(_ x: Double) -> String {
    let f = NumberFormatter()
    f.locale = momentumLocale()
    f.numberStyle = .decimal
    f.maximumFractionDigits = 2
    f.minimumFractionDigits = 0
    return (f.string(from: NSNumber(value: x)) ?? LocalMath.format(x, comma: true)) + " " + symbol
  }
  private func dateText(_ d: Date) -> String { ruDate(d, "d MMM yyyy") }
  private var goalTitle: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("Моя цель") : name
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack {
          VStack(alignment: .leading, spacing: 4) {
            Text(L("Твоя цель")).font(.system(size: 24, weight: .semibold))
            Text(L("Рассчитай маршрут, а не просто сумму.")).font(.subheadline).foregroundStyle(
              .secondary)
          }
          Spacer(minLength: 12)
          MomentumDropdown(
            title: L("Валюта"), selection: $currency,
            items: [("EUR", "EUR €"), ("USD", "USD $"), ("UAH", "UAH ₴")], compact: true
          ).frame(width: 110)
        }
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .top, spacing: 21) {
            hero.frame(minWidth: 350, maxWidth: .infinity)
            inputs.frame(width: 340)
          }
          VStack(alignment: .leading, spacing: 18) {
            hero
            inputs
          }
        }
        if let p = forecast, !p.payments.isEmpty {
          schedule(p)
        }
        HStack {
          Text(L("Взносы без процентов. Учитывается выбранная дата первого платежа.")).font(
            .caption
          ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 10)
          Button {
            if let p = forecast { onCreateNote(L("Накопления · ") + goalTitle, summaryText(p)) }
          } label: {
            Label(
              creating ? L("Сохраняю…") : L("Записать в заметки"), systemImage: "square.and.pencil")
          }.buttonStyle(MomentumPrimaryStyle()).disabled(forecast == nil || creating)
        }
      }.padding(25).frame(maxWidth: 1120).frame(maxWidth: .infinity, alignment: .top)
    }
  }
  private var hero: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .firstTextBaseline) {
        Text(goalTitle).font(.system(size: 21, weight: .medium)).lineLimit(2)
        Spacer()
        Text(dateText(targetDate.wrappedValue)).font(.caption).foregroundStyle(.secondary)
      }
      if let p = forecast {
        VStack(alignment: .leading, spacing: 7) {
          Text(
            p.remaining == 0
              ? L("Цель достигнута")
              : p.expired
                ? L("Срок прошёл")
                : p.dates.isEmpty ? L("Осталось внести до срока") : L("Откладывай каждый месяц")
          ).font(.subheadline).foregroundStyle(.secondary)
          Text(money(p.remaining == 0 ? 0 : p.expired ? p.remaining : p.monthly)).font(
            .system(size: 49, weight: .medium, design: .default)
          ).tracking(-1.5).monospacedDigit().foregroundStyle(accent).lineLimit(1)
            .minimumScaleFactor(0.5)
          if p.remaining > 0, !p.dates.isEmpty {
            Text(LT("{0} взносов · до ", ["\(p.dates.count)"]) + dateText(p.deadline)).font(
              .caption
            ).foregroundStyle(.secondary)
          }
        }
        VStack(alignment: .leading, spacing: 10) {
          GeometryReader { g in
            ZStack(alignment: .leading) {
              Capsule().fill(uiTone.opacity(0.09))
              Capsule().fill(accent).frame(width: max(0, g.size.width * p.progress))
            }
          }.frame(height: 7)
          HStack {
            Text(money(p.saved) + L(" накоплено")).font(.caption.weight(.medium))
            Spacer()
            Text(money(p.target) + L(" цель")).font(.caption).foregroundStyle(.secondary)
          }
          HStack {
            Text(L("Осталось ") + money(p.remaining)).foregroundStyle(.secondary)
            Spacer()
            Text("\(Int((p.progress*100).rounded()))%").foregroundStyle(accent)
          }.font(.caption.monospacedDigit())
        }
        if p.expired {
          Label(L("Выбери новую дату цели."), systemImage: "calendar.badge.exclamationmark").font(
            .callout
          ).foregroundStyle(.orange)
        } else if p.dates.isEmpty && p.remaining > 0 {
          Label(
            L("До срока нет запланированного взноса. Измени дату первого платежа."),
            systemImage: "calendar.badge.exclamationmark"
          ).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else if let free = p.available, p.remaining > 0 {
          Line()
          budgetBar(p, free: free)
          if let after = p.freeAfterPayment {
            if after >= 0 {
              Label(
                L("После взноса останется ") + money(after) + L(" в месяц."),
                systemImage: "checkmark.circle.fill"
              ).font(.callout).foregroundStyle(accent)
            } else {
              VStack(alignment: .leading, spacing: 5) {
                Label(
                  L("Не хватает ") + money(-after) + L(" в месяц"),
                  systemImage: "exclamationmark.circle"
                ).font(.callout.weight(.medium)).foregroundStyle(.orange)
                if let possible = p.reachable {
                  Text(L("С таким бюджетом к сроку получится накопить ") + money(possible) + ".")
                    .font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        } else if p.income == nil, p.remaining > 0 {
          Text(L("Добавь доход, чтобы проверить, реально ли уложиться в срок.")).font(.caption)
            .foregroundStyle(.secondary)
        }
      } else {
        Text("—").font(.system(size: 49, weight: .light)).foregroundStyle(.secondary)
        Text(L("Введи сумму цели, сколько уже есть и к какой дате хочешь её достичь.")).font(
          .callout
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(
      LinearGradient(
        colors: [Color(hex: "1B211E"), Color(hex: "121413")], startPoint: .topLeading,
        endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18)
    ).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(accent.opacity(0.16)))
  }
  private func budgetBar(_ p: GoalForecast, free: Double) -> some View {
    let total = max(1, p.income ?? 0)
    let expense = min(total, p.expenses)
    let payment = min(max(0, total - expense), p.monthly)
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(L("Распределение дохода")).font(.subheadline.weight(.medium))
        Spacer()
        Text(money(p.income ?? 0)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      GeometryReader { g in
        HStack(spacing: 2) {
          Rectangle().fill(Color(white: 0.31)).frame(
            width: max(0, g.size.width * expense / total - 1))
          Rectangle().fill(accent).frame(width: max(0, g.size.width * payment / total - 1))
          Rectangle().fill(Color(white: 0.16))
        }.clipShape(RoundedRectangle(cornerRadius: 4))
      }.frame(height: 9)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          legend(L("Расходы"), p.expenses, Color(white: 0.31))
          Spacer()
          legend(L("Взнос"), payment, accent)
          Spacer()
          legend(L("Свободно"), max(0, free - p.monthly), Color(white: 0.25))
        }
        VStack(alignment: .leading, spacing: 7) {
          legend(L("Расходы"), p.expenses, Color(white: 0.31))
          legend(L("Взнос"), payment, accent)
          legend(L("Свободно"), max(0, free - p.monthly), Color(white: 0.25))
        }
      }
    }
  }
  private func legend(_ label: String, _ amount: Double, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        Circle().fill(color).frame(width: 6, height: 6)
        Text(label).font(.caption).foregroundStyle(.secondary)
      }
      Text(money(amount)).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1)
    }
  }
  private var inputs: some View {
    VStack(alignment: .leading, spacing: 15) {
      VStack(alignment: .leading, spacing: 7) {
        Text(L("Название цели")).font(.caption).foregroundStyle(.secondary)
        TextField(L("Например, переезд"), text: $name).textFieldStyle(.plain).font(
          .system(size: 16, weight: .medium)
        ).padding(11).background(uiTone.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
      }
      HStack(alignment: .top, spacing: 10) {
        amountField(L("Нужная сумма"), "5 000", $target)
        amountField(L("Уже есть"), "0", $saved)
      }
      VStack(alignment: .leading, spacing: 7) {
        Text(L("К какой дате?")).font(.caption).foregroundStyle(.secondary)
        DatePicker(L("Срок"), selection: targetDate, displayedComponents: .date).labelsHidden()
          .environment(\.locale, momentumLocale())
        HStack(spacing: 6) {
          ForEach([3, 6, 12], id: \.self) { months in
            Button(LT("{0} мес.", ["\(months)"])) {
              if let next = Calendar.current.date(byAdding: .month, value: months, to: Date()) {
                deadline = next.timeIntervalSince1970
              }
            }.buttonStyle(MomentumGlassStyle())
          }
        }
      }
      Line()
      HStack(alignment: .top, spacing: 10) {
        amountField(L("Доход в месяц"), "900", $income)
        amountField(L("Расходы"), "400", $expenses)
      }
      VStack(alignment: .leading, spacing: 7) {
        Text(L("Дата первого взноса")).font(.caption).foregroundStyle(.secondary)
        DatePicker(L("Первый взнос"), selection: firstDate, displayedComponents: .date)
          .labelsHidden().environment(\.locale, momentumLocale())
        Button(L("Начать сегодня")) {
          firstDate.wrappedValue = Calendar.current.startOfDay(for: Date())
        }.buttonStyle(.plain).font(.caption).foregroundStyle(accent)
      }
    }.padding(19).background(surface.opacity(0.76), in: RoundedRectangle(cornerRadius: 15)).overlay(
      RoundedRectangle(cornerRadius: 15).strokeBorder(hairline))
  }
  private func amountField(_ label: String, _ placeholder: String, _ value: Binding<String>)
    -> some View
  {
    let invalid = GoalForecast.amount(value.wrappedValue) == nil
    return VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
      HStack(spacing: 4) {
        TextField(placeholder, text: value).textFieldStyle(.plain).font(
          .system(size: 17, weight: .medium)
        ).monospacedDigit()
        Text(symbol).font(.caption).foregroundStyle(.secondary)
      }.padding(9).background(uiTone.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)).overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          invalid ? Color.orange.opacity(0.8) : hairline))
      if invalid { Text(L("Проверь сумму")).font(.caption2).foregroundStyle(.orange) }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func schedule(_ p: GoalForecast) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text(L("Маршрут к цели")).font(.headline)
        Spacer()
        Button(showSchedule ? L("Свернуть") : L("Все взносы")) { showSchedule.toggle() }
          .buttonStyle(.plain).font(.caption).foregroundStyle(accent)
      }
      let list = showSchedule ? p.payments : Array(p.payments.prefix(3))
      ForEach(list) { row in
        HStack(spacing: 12) {
          Circle().strokeBorder(accent.opacity(0.65), lineWidth: 1).frame(width: 8, height: 8)
          Text(dateText(row.date)).font(.callout)
          Spacer()
          Text("+ " + money(row.amount)).font(.callout.monospacedDigit()).foregroundStyle(accent)
          Text(money(row.total)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(
            minWidth: 80, alignment: .trailing)
        }
        if row.id != list.last?.id { Line() }
      }
      if !showSchedule, p.payments.count > 3, let last = p.payments.last {
        HStack {
          Text("…")
          Spacer()
          Text(dateText(last.date) + " · " + money(last.total) + L(" накоплено")).font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }.padding(18).background(surface.opacity(0.59), in: RoundedRectangle(cornerRadius: 13)).overlay(
      RoundedRectangle(cornerRadius: 13).strokeBorder(hairline))
  }
  private func summaryText(_ p: GoalForecast) -> String {
    var result =
      L("Цель: ") + money(p.target) + L("\nУже накоплено: ") + money(p.saved) + L("\nСрок: ")
      + dateText(p.deadline) + L("\nОсталось: ") + money(p.remaining)
    if !p.dates.isEmpty {
      result += LT("\nВзносов: {0}\nВ месяц: ", ["\(p.dates.count)"]) + money(p.monthly)
    }
    if let free = p.freeAfterPayment { result += L("\nПосле взноса и расходов: ") + money(free) }
    if !p.payments.isEmpty {
      result +=
        L("\n\nПлан:\n")
        + p.payments.map { dateText($0.date) + " · " + money($0.amount) }.joined(separator: "\n")
    }
    return result
  }
}
