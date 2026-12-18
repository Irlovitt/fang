import Combine
import SwiftUI
import FangCore

struct TestPage: View {
    @EnvironmentObject private var model: AppModel
    let mouse: Mouse
    @Local private var rates: [String: Int] = [:]
    @Local private var peaks: [String: Int] = [:]
    @Local private var matching = false
    @Local private var totals: [String: MovementMonitor.Reading] = [:]
    @Local private var reference: String? = nil
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    private var family: Family { mouse.product.family }

    var body: some View {
        Form {
            Section("Measured polling rate") {
                if rates.isEmpty { Text("Move a mouse in fast circles.").foregroundStyle(.secondary) }
                ForEach(rates.keys.sorted(), id: \.self) { name in
                    HStack {
                        Text(name)
                        Spacer()
                        Text("\(rates[name] ?? 0) Hz now, \(peaks[name] ?? 0) Hz peak").monospacedDigit()
                    }
                }
                Text("A mouse only reports while it moves, so slow movement reads lower than the setting.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Match another mouse") {
                Text("Hold both mice side by side, press Start, and push them together in a straight line for about 20 cm. Then press Stop.")
                Button(matching ? "Stop" : "Start") {
                    if !matching { totals = [:]; reference = nil; _ = model.movement.take() }
                    matching.toggle()
                }
                if !matching, !totals.isEmpty { result }
            }
        }
        .formStyle(.grouped)
        .onAppear { if !model.demo { model.movement.start() } }
        .onDisappear { model.movement.stop() }
        .onReceive(clock) { _ in sample() }
    }

    private var others: [String] { totals.keys.filter { $0 != family.name }.sorted() }

    @ViewBuilder private var result: some View {
        if totals[family.name] == nil {
            Text("The \(family.name) didn't move. Try again with both mice.")
        } else if others.isEmpty {
            Text("Only one mouse moved. Try again with both.")
        } else {
            Picker("Match it to", selection: $reference) {
                Text("Choose…").tag(String?.none)
                ForEach(others, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            if let reference, let dpi = matched(reference) {
                HStack {
                    Text("\(dpi) DPI feels like the \(reference).")
                    Spacer()
                    Button("Use \(dpi) DPI") {
                        model.edit(family) { s in if s.stages.indices.contains(s.activeStage) { s.stages[s.activeStage] = DPI(dpi) } }
                        totals = [:]
                    }
                }
            }
        }
    }

    private func matched(_ other: String) -> Int? {
        let s = model.settings(family)
        guard s.stages.indices.contains(s.activeStage), let mine = totals[family.name], let theirs = totals[other] else { return nil }
        return Sensitivity.match(dpi: s.stages[s.activeStage].x, counts: mine.distance, referenceCounts: theirs.distance, family: family)
    }

    private func sample() {
        let new = model.movement.take()
        for (name, r) in new {
            let hz = r.reports * 2
            rates[name] = hz
            peaks[name] = max(peaks[name] ?? 0, hz)
            if matching {
                var t = totals[name] ?? MovementMonitor.Reading()
                t.x += r.x; t.y += r.y
                totals[name] = t
            }
        }
        for name in rates.keys where new[name] == nil { rates[name] = 0 }
    }
}
