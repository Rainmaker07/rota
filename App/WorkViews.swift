import SwiftUI

/// One person's contract and time off, for making rotas.
struct WorkPage: View {
    @EnvironmentObject private var store: Store
    let person: UUID
    @State private var from = Date()
    @State private var to = Date()
    @State private var kind = TimeOff.Kind.holiday

    private var work: Binding<WorkDetails> {
        Binding {
            store.data.people.first { $0.id == person }?.workDetails ?? WorkDetails()
        } set: { new in
            if let index = store.data.people.firstIndex(where: { $0.id == person }) { store.data.people[index].work = new }
        }
    }

    var body: some View {
        let details = work.wrappedValue
        Form {
            Section {
                Picker(tr("Contract"), selection: work.contract) {
                    ForEach(Contract.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Stepper(value: work.minutes, in: 60...(details.contract == .temp ? 200 * 60 : 50 * 60), step: 30) {
                    LabeledContent(tr(details.contract == .temp ? "Hours a month" : "Hours a week"),
                                   value: hoursNumber(details.minutes))
                }
                Stepper(value: work.daysPerWeek, in: 1...6) {
                    LabeledContent(tr("Days a week at most"), value: "\(details.daysPerWeek)")
                }
                Toggle(tr("Has keys"), isOn: work.hasKeys)
                Stepper(value: work.startBalance, in: -200 * 60...200 * 60, step: 30) {
                    LabeledContent(tr("Extra hours so far"), value: hoursNumber(details.startBalance))
                }
            }
            if store.data.people.first { $0.id == person }?.role?.canHaveOfficeDays == true {
                Section {
                    Stepper(value: work.officeDays, in: 0...5) {
                        LabeledContent(tr("Back office days a week"), value: "\(details.officeDays)")
                    }
                } footer: {
                    Text(tr("For managers. Tick this on a shift to use it for a whole day in the back office."))
                }
            }
            Section(tr("Shifts they can work")) {
                ForEach(store.data.settings.shifts.filter { $0.isOffice != true }) { type in
                    CheckRow(title: "\(type.title) \(type.span.text)",
                             isOn: details.shifts.isEmpty || details.shifts.contains(type.id)) { toggle(type.id) }
                }
            }
            Section(tr("Never works on")) {
                ForEach(store.openDays, id: \.self) { day in
                    CheckRow(title: Week.names[day], isOn: details.cannot.contains(day)) {
                        work.wrappedValue.cannot.formSymmetricDifference([day])
                    }
                }
            }
            Section {
                ForEach(details.timeOff.sorted { $0.from < $1.from }) { off in
                    LabeledContent(off.kind.title, value: range(off))
                        .swipeActions {
                            Button(tr("Remove"), role: .destructive) { work.wrappedValue.timeOff.removeAll { $0.id == off.id } }
                        }
                }
                DatePicker(tr("From"), selection: $from, displayedComponents: .date)
                DatePicker(tr("To"), selection: $to, in: from..., displayedComponents: .date)
                Picker(tr("Kind"), selection: $kind) {
                    ForEach(TimeOff.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Button(tr("Add")) {
                    work.wrappedValue.timeOff.append(
                        TimeOff(from: dayKey(from, Week.calendar), to: dayKey(max(from, to), Week.calendar), kind: kind))
                }
            } header: {
                Text(tr("Holidays and days off"))
            } footer: {
                Text(tr("“Can’t work” is never broken. “Would like off” is granted where possible."))
            }
        }
        .navigationTitle(tr("Contract and time off"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: from) { if to < from { to = from } }
    }

    private func toggle(_ shift: ShiftID) {
        let all = Set(store.data.settings.shifts.filter { $0.isOffice != true }.map(\.id))
        var chosen = work.wrappedValue.shifts.isEmpty ? all : work.wrappedValue.shifts
        chosen.formSymmetricDifference([shift])
        // Nothing chosen means every shift, so the last tick stays.
        if !chosen.isEmpty { work.wrappedValue.shifts = chosen == all ? [] : chosen }
    }

    private func range(_ off: TimeOff) -> String {
        func day(_ key: String) -> String { Week.date(key: key).map { Week.format($0, tr("d MMM yyyy")) } ?? key }
        return off.from == off.to ? day(off.from) : "\(day(off.from)) – \(day(off.to))"
    }
}

/// How many people each day needs.
struct StaffingPage: View {
    @EnvironmentObject private var store: Store
    @State private var date = Date()

    var body: some View {
        Form {
            ForEach(store.openDays, id: \.self) { day in
                Section(Week.names[day]) {
                    stepper(tr("People"), day, \.people)
                    stepper(tr("To open"), day, \.openers)
                    stepper(tr("To close"), day, \.closers)
                }
            }
            Section {
                ForEach(store.data.settings.extraDays.sorted { $0.day < $1.day }) { extra in
                    LabeledContent(Week.date(key: extra.day).map(Week.longDay) ?? extra.day, value: "+\(extra.people)")
                        .swipeActions {
                            Button(tr("Remove"), role: .destructive) {
                                store.data.settings.extraDays.removeAll { $0.id == extra.id }
                            }
                        }
                }
                DatePicker(tr("Date"), selection: $date, displayedComponents: .date)
                Button(tr("Add one person on this date")) { addExtra() }
            } header: {
                Text(tr("Busy dates"))
            } footer: {
                Text(tr("Add a date again for each further person."))
            }
            Section {
                Picker(tr("Shortest day"), selection: $store.data.settings.minShiftMinutes) {
                    ForEach([3, 4, 5, 6], id: \.self) { Text(hoursText($0 * 60)).tag($0 * 60) }
                }
            } footer: {
                Text(tr("Where hours call for it, a made rota shortens shifts, but not below this."))
            }
        }
    }

    private func stepper(_ title: String, _ day: Int, _ part: WritableKeyPath<Staffing, Int>) -> some View {
        let value = (store.data.settings.staffing[day] ?? Staffing())[keyPath: part]
        return Stepper {
            LabeledContent(title, value: "\(value)")
        } onIncrement: {
            set(min(30, value + 1), day, part)
        } onDecrement: {
            set(max(0, value - 1), day, part)
        }
    }

    private func set(_ value: Int, _ day: Int, _ part: WritableKeyPath<Staffing, Int>) {
        var need = store.data.settings.staffing[day] ?? Staffing()
        need[keyPath: part] = value
        store.data.settings.staffing[day] = need
    }

    private func addExtra() {
        let key = dayKey(date, Week.calendar)
        if let index = store.data.settings.extraDays.firstIndex(where: { $0.day == key }) {
            store.data.settings.extraDays[index].people += 1
        } else {
            store.data.settings.extraDays.append(ExtraDay(day: key))
        }
    }
}
