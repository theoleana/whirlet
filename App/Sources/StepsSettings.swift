import AppKit
import ConverterCore
import SwiftUI

/// The owner's combined options, while they are being made in Settings. Every change is kept at once.
final class StepsModel: ObservableObject {
    static let kinds: [FileKind] = [.pdf, .photo, .video, .sound, .document]
    let choices: StepChoices
    private let settings: AppSettings
    private let onChange: () -> Void
    @Published private(set) var options: [CombinedOption]
    /// Replaced in tests.
    var pickFolder: () -> URL? = {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories, panel.canCreateDirectories) = (false, true, true)
        (panel.prompt, panel.message) = ("Choose", "Choose where the finished file goes.")
        return panel.runModal() == .OK ? panel.url : nil
    }

    init(_ catalog: Catalog, _ settings: AppSettings, onChange: @escaping () -> Void) {
        (choices, self.settings, self.onChange, options) = (StepChoices(catalog), settings, onChange, settings.combinedOptions)
    }

    var isFull: Bool { options.count >= CombinedOption.limit }

    private func keep(_ new: [CombinedOption]) {
        options = new
        settings.combinedOptions = new
        onChange()
    }

    private func change(_ option: CombinedOption, _ body: (inout CombinedOption) -> Void) {
        guard let place = options.firstIndex(where: { $0.id == option.id }) else { return }
        var new = options
        body(&new[place])
        if new != options { keep(new) }
    }

    // MARK: Options

    func add(_ option: CombinedOption = CombinedOption(name: "", kind: .pdf)) { if !isFull { keep(options + [option]) } }

    /// Ready-made ones to start from. Left out if a step doesn't exist here.
    var examples: [(option: CombinedOption, words: String)] {
        [("Ready to email", "Clean copy, then Compress. For PDFs.", ["clean-for-sharing", "compress"]), ("Tidy scan", "Searchable, then Compress. For PDFs.", ["searchable", "compress"])].compactMap { name, words, ids in
            var steps: [CombinedOption.Step] = []
            for id in ids {
                guard let next = choices.next(after: steps, kind: .pdf).first(where: { $0.id == id }) else { return nil }
                steps.append(.init(next))
            }
            return options.contains { $0.name == name } ? nil : (CombinedOption(name: name, kind: .pdf, steps: steps), words)
        }
    }

    func delete(_ option: CombinedOption) {
        settings.starred.remove(option.id)
        settings.uses[option.id] = nil
        var hidden = settings.hidden
        hidden.forget(option.id)
        settings.hidden = hidden
        settings.watchedOptions = settings.watchedOptions.filter { $0.value != option.id }
        keep(options.filter { $0.id != option.id })
    }

    func rename(_ option: CombinedOption, _ name: String) { change(option) { $0.name = String(name.prefix(CombinedOption.longestName)) } }

    /// Steps that don't work for the new kind go, and so does everything after them.
    func setKind(_ option: CombinedOption, _ kind: FileKind) {
        change(option) { option in
            option.kind = kind
            let count = option.steps.indices.first { !choices.fits(Array(option.steps[...$0]), kind: kind) } ?? option.steps.count
            option.steps = option.steps[..<count].map { step in
                var step = step
                step.answer = choices.question(step.option, kind).flatMap { step.answer ?? $0.usualAnswer }
                return step
            }
        }
    }

    // MARK: Steps

    func next(_ option: CombinedOption) -> [WheelOption] { choices.next(after: option.steps, kind: option.kind) }

    /// As the wheel calls it now, such as "3x speed".
    func title(_ step: CombinedOption.Step) -> String { choices.rules.title(step, settings.converterSettings) }
    func title(_ step: WheelOption) -> String { title(CombinedOption.Step(step)) }

    func addStep(_ step: WheelOption, to option: CombinedOption) {
        change(option) { $0.steps.append(.init(step, answer: choices.question(step.id, option.kind)?.usualAnswer)) }
    }

    func removeStep(_ place: Int, from option: CombinedOption) { change(option) { if $0.steps.indices.contains(place) { $0.steps.remove(at: place) } } }

    func canMove(_ place: Int, by distance: Int, in option: CombinedOption) -> Bool {
        guard option.steps.indices.contains(place), option.steps.indices.contains(place + distance) else { return false }
        var steps = option.steps
        steps.swapAt(place, place + distance)
        return choices.fits(steps, kind: option.kind)
    }

    func move(_ place: Int, by distance: Int, in option: CombinedOption) {
        guard canMove(place, by: distance, in: option) else { return }
        change(option) { $0.steps.swapAt(place, place + distance) }
    }

    func answer(_ place: Int, in option: CombinedOption, _ answer: CombinedOption.Answer?) { change(option) { if $0.steps.indices.contains(place) { $0.steps[place].answer = answer } } }

    // MARK: The end

    enum End: Hashable { case usual, move, copy }

    func end(of option: CombinedOption) -> End { option.ending.map { $0.copies ? .copy : .move } ?? .usual }

    /// Changes nothing if the owner cancels.
    func setEnd(_ end: End, of option: CombinedOption) {
        guard end != .usual else { return change(option) { $0.ending = nil } }
        guard let folder = option.ending?.url ?? pickFolder() else { return objectWillChange.send() }
        change(option) { $0.ending = .init(folder: folder, copies: end == .copy) }
    }

    func chooseFolder(for option: CombinedOption) {
        guard let folder = pickFolder() else { return }
        change(option) { $0.ending = .init(folder: folder, copies: $0.ending?.copies ?? false) }
    }

    /// What to put right before it works, or nil.
    func problem(_ option: CombinedOption) -> String? {
        if option.steps.isEmpty { return nil }
        if let problem = choices.rules.problem(option) { return problem }
        if !choices.fits(option.steps, kind: option.kind) { return "These steps don't work in this order. Move or remove one." }
        if let place = option.steps.indices.first(where: { option.steps[$0].answer == nil && choices.question(option.steps[$0].option, option.kind) != nil }) {
            return "Step \(place + 1), \(title(option.steps[place])), needs a choice from you."
        }
        return nil
    }
}

struct StepsView: View {
    @ObservedObject var model: StepsModel

    var body: some View {
        card {
            Text("Several things in one drop").font(.system(size: 13, weight: .medium))
            caption("Make your own choice for the wheel, such as clean, compress, then move to a folder. Your original stays as it is.")
            if !model.examples.isEmpty { Divider() }
            ForEach(model.examples, id: \.option.name) { example in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(example.option.name).font(.system(size: 13, weight: .medium))
                        caption(example.words)
                    }
                    Spacer()
                    Button("Use") { model.add(example.option) }.disabled(model.isFull).accessibilityLabel("Use the example \(example.option.name)")
                }
            }
            Divider()
            HStack {
                Button("Make Your Own") { model.add() }.disabled(model.isFull)
                if model.isFull { caption("Up to \(CombinedOption.limit).") }
            }
        }
        ForEach(model.options) { editor($0) }
        caption("Black out, Fill in, Sign, Crop, Edit pages, Rename, Trim and Compare can't be steps, because they need you to look or decide.")
    }

    private func editor(_ option: CombinedOption) -> some View {
        card {
            HStack(spacing: 10) {
                TextField("Name", text: Binding(get: { option.name }, set: { model.rename(option, $0) }), prompt: Text("Name, such as Tidy scan")).textFieldStyle(.roundedBorder)
                Picker("For", selection: Binding(get: { option.kind }, set: { model.setKind(option, $0) })) { ForEach(StepsModel.kinds, id: \.self) { Text($0.title).tag($0) } }.fixedSize()
                Button("Delete") { model.delete(option) }.accessibilityLabel("Delete \(option.title)")
            }
            ForEach(Array(option.steps.enumerated()), id: \.element.option) { place, step in
                Divider()
                row(step, place, option)
            }
            Divider()
            let next = model.next(option)
            Menu(option.steps.isEmpty ? "Add the First Step" : "Add a Step") {
                ForEach(next, id: \.id) { step in Button { model.addStep(step, to: option) } label: { Label(model.title(step), systemImage: step.symbol) } }
            }
            .fixedSize().disabled(next.isEmpty)
            if option.steps.isEmpty { caption("It appears on the wheel once it has a step.") }
            Divider()
            HStack {
                Text("At the end").font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("At the end", selection: Binding(get: { model.end(of: option) }, set: { model.setEnd($0, of: option) })) {
                    Text("Save as usual").tag(StepsModel.End.usual)
                    Text("Move to a folder").tag(StepsModel.End.move)
                    Text("Copy to a folder").tag(StepsModel.End.copy)
                }
                .labelsHidden().fixedSize()
            }
            if let ending = option.ending {
                HStack {
                    Label((ending.folder as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Change…") { model.chooseFolder(for: option) }.accessibilityLabel("Change the folder for \(option.title)")
                }
                caption(ending.copies ? "The finished file is saved as usual, with a second copy here." : "Only the finished file goes here. Your original stays where it is.")
            }
            if let problem = model.problem(option) {
                Label { Text(problem) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ step: CombinedOption.Step, _ place: Int, _ option: CombinedOption) -> some View {
        let title = model.title(step)
        return HStack(spacing: 8) {
            Text("\(place + 1).").foregroundStyle(.secondary).monospacedDigit()
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            if let question = model.choices.question(step.option, option.kind) {
                AnswerControl(question: question, title: title, answer: Binding(get: { step.answer }, set: { model.answer(place, in: option, $0) }))
            } else if model.choices.asksAtEachDrop(step.option, option.kind) { caption("Asks at every drop, never saved") } else if step.option == "zip" { caption("Without a password") }
            button("chevron.up", "Move \(title) up", model.canMove(place, by: -1, in: option)) { model.move(place, by: -1, in: option) }
            button("chevron.down", "Move \(title) down", model.canMove(place, by: 1, in: option)) { model.move(place, by: 1, in: option) }
            button("xmark", "Remove \(title)", true) { model.removeStep(place, from: option) }
        }
    }

    private func button(_ symbol: String, _ label: String, _ isPossible: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(isPossible ? .primary : .quaternary).disabled(!isPossible).help(label).accessibilityLabel(label)
    }

    private func caption(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: Look.card)))
    }
}

/// The question that a converter would ask after the drop, answered ahead.
private struct AnswerControl: View {
    let question: InputRequest
    let title: String
    @Binding var answer: CombinedOption.Answer?

    var body: some View {
        if let size = question.size {
            picker(size.presets.map { (.size(Int($0 * Double(SizeQuestion.bytesPerMB))), "\($0.formatted()) MB") })
        } else if let text = question.text {
            TextField(title, text: Binding(get: { if case .text(let words)? = answer { words } else { "" } }, set: { answer = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : .text($0) }), prompt: Text(text.placeholder))
                .textFieldStyle(.roundedBorder).frame(width: 150)
        } else if let choice = question.choice {
            picker(choice.choices.map { (.choice($0.id), $0.title) })
        } else if let picture = question.picture {
            picker(picture.presets.map { (.picture(width: $0.width, height: $0.height), $0.title) })
        }
    }

    private func picker(_ choices: [(CombinedOption.Answer, String)]) -> some View {
        Picker(title, selection: $answer) {
            if answer == nil { Text("Choose").tag(CombinedOption.Answer?.none) }
            ForEach(Array(choices.enumerated()), id: \.offset) { Text($0.element.1).tag(Optional($0.element.0)) }
        }
        .labelsHidden().fixedSize()
    }
}
