import SwiftUI

struct BackupDateControl: View {
    @EnvironmentObject private var store: Store
    @State private var editing = false
    @State private var draft = Date()
    @State private var zone = TimeZone.current

    private var enabled: Bool { store.backupDateRule?.enabled == true }

    private func edit() {
        zone = store.backupDateRule?.timeZone ?? .current
        draft = min(store.backupDateRule?.day ?? Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date(), Date())
        editing = true
    }

    private func formatted(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "id_ID"))
        style.timeZone = zone
        return date.formatted(style)
    }

    var body: some View {
        Toggle("Hanya setelah tanggal", isOn: Binding(
            get: { enabled || editing },
            set: { value in
                if value { edit() }
                else if var rule = store.backupDateRule {
                    rule.enabled = false
                    store.setBackupDateRule(rule)
                }
            }
        ))
        .accessibilityIdentifier("auto.date.toggle")
        .sheet(isPresented: $editing) { picker }

        if let rule = store.backupDateRule, rule.enabled {
            Button(action: edit) {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text(formatted(rule.day, in: rule.timeZone))
                        Image(systemName: "calendar")
                    }.foregroundStyle(Color.accentColor)
                } label: {
                    Text("Setelah").foregroundStyle(.primary)
                }
            }
            .accessibilityIdentifier("auto.date.edit")
            VStack(alignment: .leading, spacing: 4) {
                Text("Mulai \(formatted(rule.start, in: rule.timeZone)) pukul 00.00, sesuai tanggal pengambilan.")
                if store.backfillOld {
                    Text("Jika filter dimatikan, seluruh galeri akan dipindai kembali.")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        if let count = store.skippedMediaCount {
            VStack(alignment: .leading, spacing: 4) {
                Label("\(count) media dilewati", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.subheadline.weight(.semibold))
                Text("Dihitung dari galeri yang dapat diakses berdasarkan filter tanggal atau video. Media yang sudah dicadangkan tidak dihitung.")
                    .font(.footnote).foregroundStyle(.secondary)
                if store.filterHeldCount > 0 {
                    Text("Termasuk \(store.filterHeldCount) item yang ditahan di antrean.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("auto.filter.skipped")
        } else if store.filterHeldCount > 0 {
            Text("\(store.filterHeldCount) item antrean ditahan oleh filter.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var picker: some View {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let selection = BackupDateRule(after: draft, calendar: calendar)
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DatePicker("Setelah tanggal", selection: $draft, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .environment(\.timeZone, zone)
                        .environment(\.locale, Locale(identifier: "id_ID"))
                        .accessibilityIdentifier("auto.date.picker")
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Mulai \(formatted(selection.start, in: zone))", systemImage: "calendar.badge.checkmark")
                            .font(.headline)
                        Text("Pukul 00.00 (\(zone.identifier)). Media pada tanggal yang dipilih dan sebelumnya tidak diunggah otomatis.")
                        Text("Unggahan manual, transfer yang sudah berjalan, dan cadangan lama tidak berubah.")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                }.padding(.horizontal)
            }
            .navigationTitle("Cadangkan setelah")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { editing = false }.accessibilityIdentifier("auto.date.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Terapkan") {
                        store.setBackupDateRule(selection)
                        editing = false
                    }.accessibilityIdentifier("auto.date.apply")
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
