import Foundation

/// Brief 187, rules 6 and 9: Todoist's colour names (https://developer.todoist.com/api/v1/colors.md, the `name` column,
/// the only form responses use) to the nearest colour of HITList's own palette (`Color.palette` in the app; the hosted
/// tests check every value below is one of its colours). Nearest by eye: by CIE Lab distance, except where that would
/// turn a colour a person picked for its hue grey or brown (sky blue, light blue, lavender, olive green, salmon); then
/// the palette colour of the same hue. A name Todoist adds later reads as its default, charcoal, as the docs ask.
public enum TodoistColors {
    /// Todoist's name → HITList's palette hex.
    public static let table: [String: String] = [
        "berry_red": Palette.pink,      // #B8255F
        "red": Palette.red,             // #DC4C3E
        "orange": Palette.orange,       // #C77100
        "yellow": Palette.yellow,       // #B29104
        "olive_green": Palette.green,   // #949C31 (Lab: brown, then yellow; its name says green)
        "lime_green": Palette.green,    // #65A33A
        "green": Palette.green,         // #369307
        "mint_green": Palette.teal,     // #42A393
        "teal": Palette.teal,           // #148FAD
        "sky_blue": Palette.teal,       // #319DC0 (Lab: grey and teal tie)
        "light_blue": Palette.blue,     // #6988A4 (Lab: grey; its name says blue)
        "blue": Palette.blue,           // #4180FF
        "grape": Palette.purple,        // #692EC2
        "violet": Palette.purple,       // #CA3FEE
        "lavender": Palette.pink,       // #A4698C (Lab: grey; a mauve, the pink's hue)
        "magenta": Palette.pink,        // #E05095
        "salmon": Palette.red,          // #C9766F (Lab: brown; the red's hue)
        "charcoal": Palette.gray,       // #808080
        "grey": Palette.gray,           // #999999
        "taupe": Palette.brown,         // #8F7A69
    ]

    /// HITList's palette (`Color.palette`), by name, for the table above.
    public enum Palette {
        public static let red = "#E5484D"
        public static let orange = "#F76B15"
        public static let yellow = "#F5D90A"
        public static let green = "#30A46C"
        public static let teal = "#12A594"
        public static let blue = "#5E81F4"
        public static let purple = "#B07CF5"
        public static let pink = "#E93D82"
        public static let brown = "#AD7F58"
        public static let gray = "#9A9A9A"
    }

    /// The palette hex for a Todoist colour name; an unknown or missing name is charcoal's.
    public static func hex(for name: String?) -> String {
        guard let name else { return Palette.gray }
        return table[name.trimmingCharacters(in: .whitespaces).lowercased()] ?? Palette.gray
    }
}
