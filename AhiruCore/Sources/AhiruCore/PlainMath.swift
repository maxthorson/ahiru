// Models sometimes write math as LaTeX even when asked not to. This turns the common cases
// into plain text ("$10 \cdot n^2$" → "10 · n²") so replies read normally. Dollar amounts
// and anything in `code` are left exactly as they are.
import Foundation

public func plainMath(_ text: String) -> String {
    guard text.contains("$") || text.contains("\\") else { return text }
    // Code blocks (including one still streaming in) and inline code are copied untouched.
    let code = #/```[\s\S]*?(?:```|$)|`[^`\n]+`/#
    var out = ""
    var rest = text[...]
    while let m = rest.firstMatch(of: code) {
        out += convertProse(rest[..<m.range.lowerBound]) + m.output
        rest = rest[m.range.upperBound...]
    }
    return out + convertProse(rest)
}

private func convertProse(_ text: Substring) -> String {
    let c = Array(text)
    var out = "", i = 0

    /// Index of the next `close` at or after `from`.
    func find(_ close: String, from: Int) -> Int? {
        let k = Array(close)
        var j = from
        while j + k.count <= c.count {
            if Array(c[j..<(j + k.count)]) == k { return j }
            j += 1
        }
        return nil
    }

    while i < c.count {
        let next = i + 1 < c.count ? c[i + 1] : " "
        if c[i] == "\\", next == "$" { out += "\\$"; i += 2; continue }
        let block: (skip: Int, close: String)? =
            c[i] == "\\" && next == "(" ? (2, "\\)") : c[i] == "\\" && next == "[" ? (2, "\\]") : c[i] == "$" && next == "$" ? (2, "$$") : nil
        if let block, let end = find(block.close, from: i + block.skip) {
            out += latexToPlain(c[(i + block.skip)..<end])
            i = end + block.close.count
            continue
        }
        if c[i] == "$", let end = inlineMathEnd(c, from: i) {
            out += latexToPlain(c[(i + 1)..<end])
            i = end + 1
            continue
        }
        out.append(c[i])
        i += 1
    }
    return out
}

/// Where the "$…$" starting at `start` closes, or nil if this "$" is money or a stray sign.
private func inlineMathEnd(_ c: [Character], from start: Int) -> Int? {
    guard start + 2 < c.count, !c[start + 1].isWhitespace else { return nil }
    guard let end = c[(start + 1)...].firstIndex(where: { $0 == "$" || $0.isNewline }), c[end] == "$",
          end > start + 1, !c[end - 1].isWhitespace, end + 1 >= c.count || !c[end + 1].isNumber else { return nil }
    let body = String(c[(start + 1)..<end])
    if body.contains(where: { "\\^_{=".contains($0) }) { return end }
    // No math notation in it: ordinary words mean it's prose between two dollar signs.
    let words = body.split { !$0.isLetter }.map { $0.lowercased() }
    return words.contains { proseWords.contains($0) || ($0.count >= 3 && !functions.contains($0)) } ? nil : end
}

private let proseWords: Set = ["a", "an", "at", "by", "if", "in", "is", "of", "on", "or", "to"]
private let functions: Set = ["log", "sin", "cos", "tan", "max", "min", "lim", "exp", "mod", "gcd", "det", "sec", "csc", "cot", "sinh", "cosh", "tanh"]

private let symbols: [String: String] = [
    "cdot": "·", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "ast": "·", "approx": "≈", "sim": "~", "simeq": "≃", "cong": "≅",
    "neq": "≠", "ne": "≠", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "ll": "≪", "gg": "≫", "lt": "<", "gt": ">", "equiv": "≡", "propto": "∝",
    "to": "→", "rightarrow": "→", "leftarrow": "←", "Rightarrow": "⇒", "implies": "⇒", "Leftrightarrow": "⇔", "iff": "⇔", "mapsto": "↦",
    "infty": "∞", "partial": "∂", "nabla": "∇", "sum": "∑", "prod": "∏", "int": "∫", "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆",
    "cup": "∪", "cap": "∩", "emptyset": "∅", "forall": "∀", "exists": "∃", "neg": "¬", "land": "∧", "lor": "∨", "angle": "∠", "perp": "⊥",
    "parallel": "∥", "circ": "∘", "degree": "°", "prime": "′", "ldots": "…", "dots": "…", "cdots": "…", "hbar": "ℏ", "ell": "ℓ",
    "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "langle": "⟨", "rangle": "⟩", "mid": "|", "vert": "|", "quad": " ", "qquad": " ",
    "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι",
    "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ", "phi": "φ", "varphi": "φ",
    "chi": "χ", "psi": "ψ", "omega": "ω", "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ",
    "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
    "left": "", "right": "", "big": "", "Big": "", "bigl": "", "bigr": "", "displaystyle": "", "limits": "",
]
private let wrappers: Set = ["text", "textbf", "textit", "mathrm", "mathbf", "mathit", "mathbb", "mathcal", "mathsf", "operatorname", "boxed", "vec", "hat", "bar", "overline"]

private let superscripts: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
    "0123456789+-=()abcdefghijklmnoprstuvwxyz", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻ"))
private let subscripts: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(
    "0123456789+-=()aehijklmnoprstuvx", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"))

private func latexToPlain(_ body: ArraySlice<Character>) -> String {
    var reader = LatexReader(c: Array(body))
    return reader.read().replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

private struct LatexReader {
    let c: [Character]
    var i = 0

    init(c: [Character]) { self.c = c }

    /// Reads to the end, or to the "}" that closes the current group.
    mutating func read() -> String {
        var out = ""
        while i < c.count {
            if c[i] == "}" { i += 1; break }
            if c[i] == "^" || c[i] == "_" {
                let up = c[i] == "^"
                i += 1
                out += script(argument(), up: up)
            } else {
                out += atom(after: out.last)
            }
        }
        return out
    }

    private mutating func argument() -> String {
        while i < c.count, c[i] == " " { i += 1 }
        return i < c.count ? atom(after: nil) : ""
    }

    private mutating func atom(after previous: Character?) -> String {
        let ch = c[i]
        i += 1
        switch ch {
        case "{": return read()
        case "\\": return command(after: previous)
        case "*": return "·"
        case "~": return " "
        case "&": return ""
        default: return String(ch)
        }
    }

    private mutating func command(after previous: Character?) -> String {
        guard i < c.count else { return "" }
        guard c[i].isLetter else {
            let ch = c[i]
            i += 1
            switch ch {
            case ",", ";", ":", " ": return " "
            case "!": return ""
            case "\\": return "\n"
            default: return String(ch) // \{ \} \% \_ …
            }
        }
        var name = ""
        while i < c.count, c[i].isLetter { name.append(c[i]); i += 1 }
        switch name {
        case "frac", "dfrac", "tfrac":
            let top = argument(), bottom = argument()
            let fraction = "\(isTerm(top) ? top : "(\(top))")/\(isSingle(bottom) ? bottom : "(\(bottom))")"
            // "½mv²" must not read as 1/(2mv²).
            let runsOn = i < c.count && (c[i].isLetter || c[i].isNumber || "^\\(".contains(c[i]))
            return runsOn ? "(\(fraction))" : fraction
        case "sqrt":
            var root = ""
            if i < c.count, c[i] == "[", let end = c[i...].firstIndex(of: "]") {
                root = script(String(c[(i + 1)..<end]), up: true)
                i = end + 1
            }
            let inside = argument()
            return "\(root)√\(isSingle(inside) ? inside : "(\(inside))")"
        case "begin", "end":
            _ = argument()
            return ""
        case _ where wrappers.contains(name):
            return argument()
        default:
            if let s = symbols[name] { return s }
            // \log, \sin and anything unknown: keep the word, without gluing it to what came before.
            return (previous.map { $0.isLetter || $0.isNumber } == true ? " " : "") + name
        }
    }

    /// Fine on top of a fraction without parentheses: "2n", "V".
    private func isTerm(_ s: String) -> Bool { !s.contains { " +-−=/·×".contains($0) } }

    /// Fine under a fraction or root without parentheses: a number, one symbol like "R₁", or a word.
    private func isSingle(_ s: String) -> Bool {
        if s.allSatisfy({ $0.isNumber && $0.isASCII || $0 == "." }) { return true }
        if s.count >= 3, s.allSatisfy(\.isLetter) { return !s.contains { superscripts.values.contains($0) || subscripts.values.contains($0) } }
        return s.dropFirst().allSatisfy { superscripts.values.contains($0) || subscripts.values.contains($0) }
    }

    private func script(_ s: String, up: Bool) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        if up, t == "∘" || t == "°" { return "°" }
        if up, t == "′" { return t }
        let table = up ? superscripts : subscripts
        let compact = t.filter { $0 != " " }
        // Words are easier to read as x_max than as tiny letters.
        let isWord = zip(t, t.dropFirst()).contains { $0.isLetter && $1.isLetter }
        if !isWord, compact.allSatisfy({ table[$0] != nil }) { return String(compact.map { table[$0]! }) }
        let mark = up ? "^" : "_"
        return t.allSatisfy { $0.isLetter || $0.isNumber } ? mark + t : "\(mark)(\(t))"
    }
}
