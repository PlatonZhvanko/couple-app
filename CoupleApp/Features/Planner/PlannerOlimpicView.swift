import SwiftData
import SwiftUI

/// Планер «Олимпик»: колонки — корты, слева время. Копия журнала YClients, только для просмотра.
struct PlannerOlimpicView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountStore.self) private var account
    @Query(filter: #Predicate<PlannerOlimpicDay> { $0.deletedAt == nil })
    private var days: [PlannerOlimpicDay]
    /// Глазик: «не пришёл» по умолчанию скрыты при каждом входе; нажатие показывает их.
    @State private var hideNoShow = true
    @State private var selectedDay = PlannerCalendar.calendar.startOfDay(for: .now)
    @State private var detail: PlannerOlimpicDay.Booking?
    /// Несколько записей в одном времени: выбор, какую посмотреть.
    @State private var pickChoices: [PlannerOlimpicDay.Booking] = []
    @State private var showPick = false
    @State private var showDatePicker = false
    /// Свежие данные, полученные сейчас из YClients (через функцию Supabase).
    @State private var live: [String: PlannerOlimpicDay.Payload] = [:]
    @State private var loading = false
    @State private var loadFailed = false
    @State private var lastRefresh = Date.now

    private let timeWidth: CGFloat = 44
    private let firstSlot = 14   // 7:00
    private let lastSlot = 48    // 0:00
    private var cal: Calendar { PlannerCalendar.calendar }

    private var dayKey: String {
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: selectedDay)
    }

    private var record: PlannerOlimpicDay? { days.first { $0.day == dayKey } }

    /// Что показываем: свежий ответ, иначе сохранённое в памяти телефона, иначе копию с сервера синхронизации.
    private var shown: PlannerOlimpicDay.Payload? {
        live[dayKey] ?? PlannerOlimpicCache.load(dayKey) ?? record?.payload
    }

    private func refresh() async {
        let key = dayKey
        guard let client = account.client else { loadFailed = true; return }
        loading = true
        defer { loading = false }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["action": "olimpic", "day": key])
            let data = try await client.callFunction("yclients-sync", body: body)
            let payload = try JSONDecoder().decode(PlannerOlimpicDay.Payload.self, from: data)
            live[key] = payload
            lastRefresh = .now
            PlannerOlimpicCache.save(payload, key: key)
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    /// Колонки кортов: берём с любого дня, чтобы набор не «прыгал» на пустых днях.
    private var courts: [PlannerOlimpicDay.Court] {
        let raw: [PlannerOlimpicDay.Court]
        if let own = shown?.courts, !own.isEmpty { raw = own }
        else { raw = days.max(by: { $0.day < $1.day })?.courts ?? [] }
        // «Администратор» — не корт.
        return raw.filter { !$0.name.lowercased().contains("админ") }
    }

    private var bookings: [PlannerOlimpicDay.Booking] {
        // Только записи кортов из списка колонок (без «Администратора»), в том числе в уже сохранённых днях.
        let ids = Set(courts.map(\.id))
        let all = (shown?.bookings ?? []).filter { ids.contains($0.court) && !(hideNoShow && $0.status == "noshow") }
        return all
    }

    /// Записи клиента внутри события не рисуем отдельной серой накладкой (данные остаются, видны при нажатии).
    /// Работает и для уже сохранённых дней, т.к. фильтр применяется при показе.
    private func dropOwnOverlaps(_ list: [PlannerOlimpicDay.Booking]) -> [PlannerOlimpicDay.Booking] {
        func key(_ b: PlannerOlimpicDay.Booking) -> String {
            b.client.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func rank(_ b: PlannerOlimpicDay.Booking) -> (Int, Int, Int) {
            (b.nastya == true || b.zhvanko == true ? 0 : (b.group == true ? 1 : 2), -b.length, b.id)
        }
        return list.filter { b in
            // Запись участника внутри группового события (турнир, группа) отдельной накладкой не рисуем.
            // Записи тренеров (Настя/Платоня) не прячем: они должны гореть в Олимпике всегда.
            if b.group != true, b.nastya != true, b.zhvanko != true, let (s0, e0) = interval(b),
               list.contains(where: { a in
                   guard a.group == true, let (s2, e2) = interval(a) else { return false }
                   return s2 < e0 && e2 > s0
               }) { return false }
            guard let (s, e) = interval(b), !key(b).isEmpty else { return true }
            return !list.contains { a in
                guard a.id != b.id, a.court == b.court, key(a) == key(b),
                      let (s2, e2) = interval(a), s2 < e, e2 > s else { return false }
                return rank(a) < rank(b)
            }
        }
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private func start(_ b: PlannerOlimpicDay.Booking) -> Date? { Self.isoFormatter.date(from: b.start) }

    /// Цвет блока: Настины записи (ресурс «Новик Анастасия») — прозрачный жёлтый с обводкой,
    /// «не пришёл» — красный, падел — синий, остальные (теннис) — зелёный.
    private func isPadel(_ b: PlannerOlimpicDay.Booking) -> Bool {
        guard let court = courts.first(where: { $0.id == b.court }) else { return false }
        if let kind = court.kind { return kind == "padel" }
        let name = court.name.lowercased()
        return name.contains("падел") || name.contains("padel")
    }

    /// Основной цвет блока (для заливки, обводки и значка статуса).
    private func fillColor(_ b: PlannerOlimpicDay.Booking) -> Color {
        if b.status == "noshow" { return Color(red: 0.95, green: 0.25, blue: 0.30) }
        // Оба ресурса: алый; только Жванко: розовый; только Новик: жёлтый.
        if b.nastya == true && b.zhvanko == true { return Color(red: 1.0, green: 0.12, blue: 0.38) }
        if b.zhvanko == true { return Color(red: 1.0, green: 0.50, blue: 0.75) }
        if b.nastya == true { return Color(red: 1.0, green: 0.78, blue: 0.10) }
        // Групповые события: на падел-кортах — тёмно-синие, на остальных — тёмно-зелёные.
        if b.group == true {
            return isPadel(b) ? Color(red: 0.04, green: 0.16, blue: 0.62) : Color(red: 0.0, green: 0.30, blue: 0.14)
        }
        return isPadel(b) ? Color(red: 0.20, green: 0.52, blue: 0.98) : Color(red: 0.13, green: 0.72, blue: 0.40)
    }

    /// Запись одного из тренеров (Настя и/или Платоня): рисуется с обводкой и значком YClients.
    private func isYC(_ b: PlannerOlimpicDay.Booking) -> Bool { b.nastya == true || b.zhvanko == true }

    private func statusName(_ status: String) -> String {
        switch status {
        case "arrived": return "Пришёл"
        case "confirmed": return "Подтверждён"
        case "noshow": return "Не пришёл"
        default: return "Ожидание"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            GeometryReader { geo in
                let columnWidth = max(48, (geo.size.width - timeWidth) / CGFloat(max(courts.count, 1)))
                let slots = lastSlot - firstSlot
                let headerHeight: CGFloat = 34
                let fit = (geo.size.height - headerHeight - 8) / CGFloat(slots)
                let slotHeight = max(fit, 15)
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(width: timeWidth, height: headerHeight)
                            timeColumn(slotHeight: slotHeight)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(spacing: 0) {
                                HStack(spacing: 0) {
                                    ForEach(courts, id: \.id) { court in
                                        Text(court.name)
                                            .font(.system(size: 9, weight: .semibold))
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                            .minimumScaleFactor(0.7)
                                            .frame(width: columnWidth, height: headerHeight)
                                    }
                                }
                                .background(Color(.secondarySystemBackground))
                                HStack(spacing: 0) {
                                    ForEach(courts, id: \.id) { court in
                                        courtColumn(court, width: columnWidth, slotHeight: slotHeight)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
                .scrollDisabled(fit >= 15)
                .overlay {
                    if courts.isEmpty {
                        Group {
                            if loading { ProgressView("Загружаю журнал…") }
                            else { Text("Нет интернета: журнал посмотреть нельзя.\nКак только появится связь, он загрузится сам.") }
                        }
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: dayKey) { await refresh() }
        .task {
            // Пока экран открыт и связи не было, пробуем снова.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                // Пока журнал открыт: каждые 5 минут обновляем день; при ошибке пробуем чаще.
                if loadFailed || shown == nil || Date.now.timeIntervalSince(lastRefresh) >= 300 { await refresh() }
            }
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                DatePicker("День", selection: Binding(
                    get: { selectedDay },
                    set: { selectedDay = cal.startOfDay(for: $0) }
                ), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Какой день смотреть")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Сегодня") { selectedDay = cal.startOfDay(for: .now) }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Готово") { showDatePicker = false }
                        }
                    }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("Что посмотреть?", isPresented: $showPick, titleVisibility: .visible) {
            ForEach(pickChoices) { b in
                Button("\(b.client), \(timeText(start(b) ?? .now))") { detail = b }
            }
            Button("Отмена", role: .cancel) {}
        }
        .sheet(item: $detail) { booking in
            detailView(booking)
                .presentationDetents([.height(260)])
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark") }
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
            VStack(spacing: 0) {
                Text("Олимпик").font(.caption.weight(.semibold)).foregroundStyle(Color.plannerToday)
                Label(PlannerCalendar.dayTitle(selectedDay), systemImage: "calendar").font(.headline)
            }
            .frame(minWidth: 150)
            .contentShape(Rectangle())
            .onTapGesture { showDatePicker = true }
            Button { move(1) } label: { Image(systemName: "chevron.right") }
            Spacer()
            Button { withAnimation { hideNoShow.toggle() } } label: {
                Image(systemName: hideNoShow ? "eye.slash" : "eye.fill")
                    .foregroundStyle(hideNoShow ? Color.secondary : Color.plannerToday)
            }
            .accessibilityLabel(hideNoShow ? "Показать «не пришёл»" : "Скрыть «не пришёл»")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func move(_ step: Int) {
        withAnimation { selectedDay = PlannerCalendar.addDays(step, to: cal.startOfDay(for: selectedDay)) }
    }

    private func timeColumn(slotHeight: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            ForEach(firstSlot..<lastSlot, id: \.self) { slot in
                let isHour = slot % 2 == 0
                Text(String(format: "%d:%02d", slot / 2, isHour ? 0 : 30))
                    .font(.system(size: isHour ? 11 : 9, weight: isHour ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isHour ? Color.primary : Color.secondary)
                    .fixedSize()
                    .padding(.trailing, 6)
                    .offset(y: CGFloat(slot - firstSlot) * slotHeight - 7)
            }
        }
        .frame(width: timeWidth, height: slotHeight * CGFloat(lastSlot - firstSlot), alignment: .topTrailing)
        .padding(.top, 6)
    }

    private func courtColumn(_ court: PlannerOlimpicDay.Court, width: CGFloat, slotHeight: CGFloat) -> some View {
        let dayStart = cal.startOfDay(for: selectedDay)
        let origin = dayStart.addingTimeInterval(Double(firstSlot * 30 * 60))
        let perSecond = slotHeight / (30 * 60)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(firstSlot..<lastSlot, id: \.self) { slot in
                    Rectangle().fill(Color.clear)
                        .frame(height: slotHeight)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Color.secondary.opacity(slot % 2 == 0 ? 0.3 : 0.12)).frame(height: 0.5)
                        }
                }
            }
            ForEach(layers(for: court.id), id: \.booking.id) { layer in
                let b = layer.booking
                if let begin = start(b) {
                    let top = begin.timeIntervalSince(origin) * perSecond
                    let height = max(Double(b.length) * perSecond - 1, 8)
                    if top + height > 0 {
                        // Запись поверх другой: узкая, серая, справа; нижняя остаётся своего цвета.
                        block(b, begin: begin, width: layer.onTop ? width / 2 : width, height: height, gray: layer.onTop)
                            .offset(x: layer.onTop ? width / 2 : 0, y: top)
                    }
                }
            }
        }
        .frame(width: width, height: slotHeight * CGFloat(lastSlot - firstSlot))
        .overlay(alignment: .leading) { Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 0.5) }
        .padding(.top, 6)
    }

    private func block(_ b: PlannerOlimpicDay.Booking, begin: Date, width: CGFloat, height: CGFloat, gray: Bool = false) -> some View {
        let end = begin.addingTimeInterval(Double(b.length))
        return VStack(alignment: .leading, spacing: 0) {
            Text(b.client).font(.system(size: 9, weight: .semibold)).lineLimit(height > 36 ? 3 : 1)
            if height > 24 {
                Text("\(timeText(begin))–\(timeText(end))").font(.system(size: 8).monospacedDigit())
            }
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 2)
        .padding(.vertical, 1)
        .frame(width: width - 2, height: height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill((gray ? Color.gray : fillColor(b)).opacity(gray ? 0.75 : (b.status == "noshow" && !isYC(b) ? 0.80 : 0.30)))
                .overlay {
                    // «Не пришёл» у обычных записей — плотный красный без обводки; у Настиных — прозрачный с обводкой и значком Y.
                    if !gray && !(b.status == "noshow" && !isYC(b)) {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(fillColor(b).opacity(0.9), lineWidth: 1)
                    }
                }
        )
        .overlay(alignment: .topTrailing) {
            if b.zhvanko == true && b.nastya == true { Text("❤️").font(.system(size: 9)).padding(1) }
            else if b.nastya == true { ClientsYClientsBadge(size: 9).padding(1) }
        }
        .overlay(alignment: .topLeading) { if b.zhvanko == true { ClientsYClientsBadge(size: 9).padding(1) } }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 1)
        .contentShape(Rectangle())
        .onTapGesture { tap(b) }
    }

    private struct Layer { let booking: PlannerOlimpicDay.Booking; let onTop: Bool }

    private func interval(_ b: PlannerOlimpicDay.Booking) -> (Date, Date)? {
        guard let begin = start(b) else { return nil }
        return (begin, begin.addingTimeInterval(Double(b.length)))
    }

    /// Записи корта по порядку: та, что накладывается на более раннюю, рисуется сверху (серой).
    private func layers(for court: Int) -> [Layer] {
        let list = dropOwnOverlaps(bookings.filter { $0.court == court }).sorted {
            let a = start($0) ?? .distantPast, c = start($1) ?? .distantPast
            if a != c { return a < c }
            if ($0.group == true) != ($1.group == true) { return $0.group == true }
            return $0.length > $1.length
        }
        var result: [Layer] = []
        var coveredUntil = Date.distantPast
        for b in list {
            guard let (begin, end) = interval(b) else { continue }
            result.append(Layer(booking: b, onTop: begin < coveredUntil))
            if end > coveredUntil, begin >= coveredUntil { coveredUntil = end }
            else if begin < coveredUntil { /* верхняя не удлиняет «нижний» слой */ }
        }
        return result
    }

    /// Нажатие: если в этом времени несколько записей, предлагаем выбрать.
    private func tap(_ b: PlannerOlimpicDay.Booking) {
        guard let (begin, end) = interval(b) else { detail = b; return }
        let same = bookings.filter { other in
            guard other.court == b.court, let (s, e) = interval(other) else { return false }
            return s < end && e > begin
        }.sorted { (start($0) ?? .distantPast) < (start($1) ?? .distantPast) }
        if same.count > 1 { pickChoices = same; showPick = true } else { detail = b }
    }

    private func timeText(_ date: Date) -> String {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Просмотр записи: только чтение.
    private func detailView(_ b: PlannerOlimpicDay.Booking) -> some View {
        let begin = start(b) ?? .now
        let end = begin.addingTimeInterval(Double(b.length))
        let court = courts.first { $0.id == b.court }?.name ?? ""
        return VStack(alignment: .leading, spacing: 10) {
            Text(b.client).font(.title3.weight(.semibold))
            Label("\(timeText(begin))–\(timeText(end))", systemImage: "clock")
            if !court.isEmpty { Label(court, systemImage: "tennisball") }
            if let service = b.service, !service.isEmpty { Label(service, systemImage: "list.bullet") }
            if b.group == true {
                Label("Групповое событие" + ((b.count ?? 0) > 0 ? ", записано \(b.count ?? 0)" : ""), systemImage: "person.3")
            } else {
                Label(statusName(b.status), systemImage: "circle.fill").foregroundStyle(fillColor(b))
            }
            if b.group == true, let names = b.names, !names.isEmpty {
                Text("Записаны в YClients: \(names.count)").font(.subheadline.weight(.semibold))
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                            Label(name, systemImage: "person")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("Только просмотр: запись берётся из YClients.")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
