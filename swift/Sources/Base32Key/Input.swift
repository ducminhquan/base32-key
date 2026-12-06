extension Base32Key {
    /// Formats raw user input as a key, while the user types: it drops
    /// whitespace, applies the letter case and puts hyphens between groups.
    /// Partial input is fine, and characters outside the alphabet are kept
    /// so `validate` can flag them. With `options.groups`, input beyond that
    /// many groups is dropped. `.auto` formats as uppercase.
    ///
    ///     Base32Key.formatInput("222et3zz")  // "222ET-3ZZ"
    public static func formatInput(_ raw: String, options: KeyOptions = .default) -> String {
        var o = options
        o.normalize = true
        if o.letterCase == .auto { o.letterCase = .upper }
        var rest = raw
        let p = o.prefixValue
        if !p.isEmpty {
            let cleaned = removeSeparators(raw).uppercased()
            if p.uppercased().hasPrefix(cleaned) {
                return cleaned  // still typing the prefix
            }
            if let stripped = stripPrefix(raw, o) { rest = stripped }
        }
        var groups = splitKey(rest, o)
        if let limit = o.expectedGroups, groups.count > limit {
            groups = Array(groups.prefix(limit))
        }
        return addPrefix(groups.joined(separator: o.grouped ? "-" : ""), p)
    }

    /// Returns up to `limit` valid keys close to a mistyped one, for a
    /// "Did you mean" hint. Each invalid group is repaired by swapping two
    /// neighbouring characters or replacing a look-alike (2/Z, 5/S, 8/B,
    /// U/V/Y, 0/O/D/Q …). Input is always normalized. Returns an empty array
    /// for a valid key or when nothing close is found, with the same
    /// suggestions as `suggest` in the npm package.
    public static func suggest(_ key: String, options: KeyOptions = .default, limit: Int = 5) -> [String] {
        let limit = limit > 0 ? limit : 5
        var o = options
        o.normalize = true
        let cases: [LetterCase] = o.letterCase == .auto ? [.upper, .lower] : [o.letterCase]
        var results: [String] = []
        let head = o.prefixValue.isEmpty ? "" : o.prefixValue + "-"
        let sep = o.grouped ? "-" : ""
        for letterCase in cases {
            var opts = o
            opts.letterCase = letterCase
            let res = validate(key, options: opts)
            if res.valid { return [] }
            if res.code == .invalidPrefix { continue }
            var formatOptions = opts
            formatOptions.groups = nil
            var body = Substring(formatInput(key, options: formatOptions))
            if body.hasPrefix(head) { body = body.dropFirst(head.count) }
            let parts = o.grouped ? body.split(separator: "-", omittingEmptySubsequences: false).map(String.init) : [String(body)]
            // Changing characters cannot add or remove groups.
            if let want = o.expectedGroups, parts.count != want { continue }
            let single = KeyOptions(grouped: o.grouped, checked: o.checked, letterCase: letterCase)
            var choices: [[String]] = []
            for index in res.invalidGroups {
                let valid = groupCandidates(parts[index], single.alphabet).filter { validate($0, options: single).valid }
                if valid.isEmpty {
                    choices = []
                    break
                }
                choices.append(valid)
            }
            if choices.count != res.invalidGroups.count { continue }
            func combine(_ depth: Int, _ picked: [String]) {
                if results.count >= limit { return }
                if depth == choices.count {
                    var fixed = parts
                    for (k, index) in res.invalidGroups.enumerated() { fixed[index] = picked[k] }
                    results.append(head + fixed.joined(separator: sep))
                    return
                }
                for c in choices[depth] { combine(depth + 1, picked + [c]) }
            }
            combine(0, [])
        }
        return results
    }
}

/// What a character may have been meant as. Same table as the npm package.
private let lookalikes: [Unicode.Scalar: String] = [
    "2": "Zz", "Z": "2", "5": "Ss", "S": "5", "8": "B", "B": "8",
    "6": "Gb", "G": "6C", "C": "G", "U": "VY", "V": "UY", "Y": "VU",
    "M": "N", "N": "M", "0": "DQdq", "O": "DQ", "1": "LJ7ij", "I": "LJ",
    "z": "2", "s": "5", "b": "6", "g": "9q", "q": "g9", "9": "gq",
    "u": "vy", "v": "uy", "y": "vu", "m": "n", "n": "m", "o": "dq",
    "l": "ij7", "i": "j", "j": "i",
]

private func groupCandidates(_ group: String, _ alphabet: [Unicode.Scalar]) -> [String] {
    var out: [String] = []
    var seen: Set<String> = [group]
    func add(_ s: [Unicode.Scalar]) {
        let c = String(String.UnicodeScalarView(s))
        if seen.insert(c).inserted { out.append(c) }
    }
    let r = Array(group.unicodeScalars)
    // Two neighbouring characters typed in the wrong order.
    if r.count > 1 {
        for i in 0..<(r.count - 1) {
            var s = r
            s.swapAt(i, i + 1)
            add(s)
        }
    }
    // A character misread as a look-alike.
    for (i, ch) in r.enumerated() {
        for c in (lookalikes[ch] ?? "").unicodeScalars where alphabet.contains(c) {
            var s = r
            s[i] = c
            add(s)
        }
    }
    return out
}
