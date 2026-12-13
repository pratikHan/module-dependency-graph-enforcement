/// Colors shared by the static exports (DOT, Mermaid). The HTML report defines its own,
/// with a dark variant.
enum GraphStyle {
    /// Layer backgrounds and borders, by layer index.
    static let layerFills = ["#eff6ff", "#f0fdf4", "#fffbeb", "#fdf2f8", "#f5f3ff", "#ecfeff", "#fff7ed", "#f8fafc"]
    static let layerBorders = ["#93c5fd", "#86efac", "#fcd34d", "#f9a8d4", "#c4b5fd", "#67e8f9", "#fdba74", "#cbd5e1"]

    static let node = "#ffffff"
    static let nodeBorder = "#94a3b8"
    static let external = "#f1f5f9"

    static func color(_ verdict: GraphDocument.Verdict) -> String {
        switch verdict {
        case .cycle: "#7c3aed"
        case .error: "#dc2626"
        case .warning: "#d97706"
        case .fine: "#64748b"
        }
    }

    static func layerFill(_ index: Int) -> String { layerFills[index % layerFills.count] }
    static func layerBorder(_ index: Int) -> String { layerBorders[index % layerBorders.count] }
}
