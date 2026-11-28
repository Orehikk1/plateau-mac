import SwiftUI

/// Plateau's own translations (IDEAS M10). English is the source text; each
/// other language is a dictionary from English to its translation, loaded
/// from Resources/Translations.json. Missing entries fall back to English,
/// so a new string never shows blank.
enum Lang: String, CaseIterable, Identifiable {
    case en, ru, de, fr, es, it, zh
    var id: String { rawValue }
    var name: String {
        switch self {
        case .en: return "English"
        case .ru: return "Русский"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        case .it: return "Italiano"
        case .zh: return "中文"
        }
    }
    var short: String { rawValue.uppercased() }
}

final class Translations {
    static let shared = Translations()
    private var table: [String: [String: String]] = [:]
    var current: Lang = Lang(rawValue: UserDefaults.standard.string(forKey: "lang") ?? "en") ?? .en

    private init() {
        if let data = AppResources.data("Translations", "json"),
           let t = try? JSONDecoder().decode([String: [String: String]].self, from: data) {
            table = t
        }
    }

    func text(_ s: String) -> String {
        guard current != .en else { return s }
        return table[current.rawValue]?[s] ?? s
    }
}

/// Translate a fixed UI text into the chosen language.
func tr(_ s: String) -> String { Translations.shared.text(s) }

/// The picker in the top-right corner. Changing it redraws the whole window.
struct LanguagePicker: View {
    @AppStorage("lang") private var lang = "en"
    var onChange: () -> Void
    var body: some View {
        Menu {
            ForEach(Lang.allCases) { l in
                Button(l.name) {
                    lang = l.rawValue
                    Translations.shared.current = l
                    onChange()
                }
            }
        } label: {
            Text((Lang(rawValue: lang) ?? .en).short)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Language")
    }
}
