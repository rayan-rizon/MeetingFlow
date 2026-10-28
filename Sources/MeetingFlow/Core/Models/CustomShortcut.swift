import Foundation

/// A shortcut the user made themselves: a name, a prompt and a key. Pressing it
/// during a meeting sends the prompt as a private note — it steers the answer
/// on screen ("make it shorter, add a number") or, with no answer yet, is
/// answered as a question. It never enters the transcript.
struct CustomShortcut: Codable, Identifiable, Equatable, Sendable {
    /// "custom.<uuid>". Prefixed so it can never collide with a built-in id.
    var id: String
    var name: String
    var prompt: String
    /// Nil until the user picks a key; a shortcut with no key is just a draft.
    var binding: ShortcutBinding?

    static let idPrefix = "custom."
}

/// The user's own shortcuts. They live in meeting scope, so — like every other
/// meeting key — they take nothing from other apps outside a meeting.
enum CustomShortcutStore {
    static let defaultsKey = "customShortcuts.v1"
    /// Each one is a registered system hotkey and a row in the cheat sheet.
    static let maxCount = 8
    /// Matches `ResponseManager.sendNote`, which clips the note to 600 characters.
    static let maxPromptLength = 600
    static let maxNameLength = 32
    /// Carbon hotkey ids for custom shortcuts start here (built-ins use 1…30).
    static let hotKeyBase: UInt32 = 100

    static func all(defaults: UserDefaults = .standard) -> [CustomShortcut] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([CustomShortcut].self, from: data) else { return [] }
        return decoded
    }

    static func shortcut(id: String, defaults: UserDefaults = .standard) -> CustomShortcut? {
        all(defaults: defaults).first { $0.id == id }
    }

    /// The Carbon hotkey id for a shortcut: its position in the list.
    static func hotKeyID(for id: String, defaults: UserDefaults = .standard) -> UInt32? {
        all(defaults: defaults).firstIndex { $0.id == id }.map { hotKeyBase + UInt32($0) }
    }

    /// The list position behind a Carbon hotkey id.
    static func slot(forHotKeyID id: UInt32) -> Int? {
        id >= hotKeyBase && id < hotKeyBase + UInt32(maxCount) ? Int(id - hotKeyBase) : nil
    }

    static func cleaned(name: String, prompt: String) -> (name: String, prompt: String) {
        (String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength)),
         String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxPromptLength)))
    }

    /// Adds a shortcut, or returns nil when the list is full or the prompt is empty.
    @discardableResult
    static func add(name: String, prompt: String, defaults: UserDefaults = .standard) -> CustomShortcut? {
        var list = all(defaults: defaults)
        let clean = cleaned(name: name, prompt: prompt)
        guard list.count < maxCount, !clean.prompt.isEmpty else { return nil }
        let shortcut = CustomShortcut(
            id: CustomShortcut.idPrefix + UUID().uuidString,
            name: clean.name.isEmpty ? defaultName(for: clean.prompt) : clean.name,
            prompt: clean.prompt,
            binding: nil
        )
        list.append(shortcut)
        save(list, defaults)
        return shortcut
    }

    /// Changes the name and prompt. An empty prompt is refused.
    @discardableResult
    static func update(id: String, name: String, prompt: String, defaults: UserDefaults = .standard) -> Bool {
        var list = all(defaults: defaults)
        let clean = cleaned(name: name, prompt: prompt)
        guard let index = list.firstIndex(where: { $0.id == id }), !clean.prompt.isEmpty else { return false }
        list[index].name = clean.name.isEmpty ? defaultName(for: clean.prompt) : clean.name
        list[index].prompt = clean.prompt
        save(list, defaults)
        return true
    }

    /// Binds a key, or returns why it cannot be. Nil clears the key. Never
    /// writes on failure.
    @discardableResult
    static func setBinding(_ binding: ShortcutBinding?, for id: String,
                           defaults: UserDefaults = .standard) -> ShortcutBindingError? {
        var list = all(defaults: defaults)
        guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
        if let binding, let error = ShortcutStore.validate(binding, for: id, defaults: defaults) { return error }
        list[index].binding = binding
        save(list, defaults)
        return nil
    }

    static func delete(id: String, defaults: UserDefaults = .standard) {
        var list = all(defaults: defaults)
        let before = list.count
        list.removeAll { $0.id == id }
        guard list.count != before else { return }
        save(list, defaults)
    }

    static func deleteAll(defaults: UserDefaults = .standard) {
        guard defaults.data(forKey: defaultsKey) != nil else { return }
        defaults.removeObject(forKey: defaultsKey)
        NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
    }

    /// A name from the prompt's first words, for a shortcut the user left unnamed.
    static func defaultName(for prompt: String) -> String {
        let words = prompt.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ")
        return String(words.prefix(maxNameLength))
    }

    private static func save(_ list: [CustomShortcut], _ defaults: UserDefaults) {
        if list.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: defaultsKey)
        }
        NotificationCenter.default.post(name: .shortcutBindingsChanged, object: nil)
    }
}
