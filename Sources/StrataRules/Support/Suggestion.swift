/// "Did you mean …?" for names people type: config keys, groups, module names.
public enum Suggestion {
    /// The candidate closest to `word`, if it's close enough to be a likely typo: at most 2
    /// edits away, or a third of the word's length for long words. Case is ignored.
    public static func closest(to word: String, among candidates: [String]) -> String? {
        let maximumDistance = max(2, word.count / 3)
        var best: (name: String, distance: Int)?
        for candidate in candidates.sorted() {
            let distance = editDistance(word.lowercased(), candidate.lowercased())
            if distance <= maximumDistance && distance < (best?.distance ?? .max) {
                best = (candidate, distance)
            }
        }
        return best?.name
    }
}

/// Levenshtein distance: the fewest single-character insertions, deletions or
/// substitutions that turn `a` into `b`.
func editDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    // previous[j] is the distance between the first i - 1 characters of a and the first j of b.
    var previous = Array(0...b.count)
    for i in a.indices {
        var current = [i + 1]
        for j in b.indices {
            let substitution = previous[j] + (a[i] == b[j] ? 0 : 1)
            let deletion = previous[j + 1] + 1
            let insertion = current[j] + 1
            current.append(min(substitution, deletion, insertion))
        }
        previous = current
    }
    return previous[b.count]
}
