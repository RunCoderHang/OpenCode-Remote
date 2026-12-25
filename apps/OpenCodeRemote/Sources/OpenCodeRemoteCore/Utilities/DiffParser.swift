import Foundation

public struct DiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case header
        case context
        case added
        case removed
    }

    public let id: Int
    public let kind: Kind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let text: String

    public init(id: Int, kind: Kind, oldLineNumber: Int?, newLineNumber: Int?, text: String) {
        self.id = id
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.text = text
    }
}

public struct SideBySideRow: Identifiable, Equatable, Sendable {
    public let id: Int
    public let leftNumber: Int?
    public let leftText: String?
    public let leftKind: DiffLine.Kind
    public let rightNumber: Int?
    public let rightText: String?
    public let rightKind: DiffLine.Kind
}

public enum DiffParser {
    /// Parses a standard unified git patch into structured `DiffLine` rows.
    public static func parseUnifiedPatch(_ patch: String) -> [DiffLine] {
        let rawLines = patch.components(separatedBy: "\n")
        var result: [DiffLine] = []
        var oldNum = 1
        var newNum = 1
        var idx = 0

        for line in rawLines {
            if line.hasPrefix("---") || line.hasPrefix("+++") || line.hasPrefix("diff --git") || line.hasPrefix("index ") {
                continue
            }
            if line.hasPrefix("@@") {
                if let (oStart, nStart) = parseHunkHeader(line) {
                    oldNum = oStart
                    newNum = nStart
                }
                result.append(DiffLine(id: idx, kind: .header, oldLineNumber: nil, newLineNumber: nil, text: line))
                idx += 1
                continue
            }
            if line.hasPrefix("+") {
                result.append(DiffLine(id: idx, kind: .added, oldLineNumber: nil, newLineNumber: newNum, text: String(line.dropFirst())))
                newNum += 1
                idx += 1
            } else if line.hasPrefix("-") {
                result.append(DiffLine(id: idx, kind: .removed, oldLineNumber: oldNum, newLineNumber: nil, text: String(line.dropFirst())))
                oldNum += 1
                idx += 1
            } else if line.hasPrefix(" ") || !line.isEmpty {
                let content = line.hasPrefix(" ") ? String(line.dropFirst()) : line
                if content == "\\ No newline at end of file" { continue }
                result.append(DiffLine(id: idx, kind: .context, oldLineNumber: oldNum, newLineNumber: newNum, text: content))
                oldNum += 1
                newNum += 1
                idx += 1
            }
        }
        return result
    }

    /// Computes a clean line diff for an `edit` / `write` tool call's `(oldText, newText)`.
    public static func diffTextPair(oldText: String, newText: String) -> [DiffLine] {
        let oldLines = oldText.isEmpty ? [] : oldText.components(separatedBy: "\n")
        let newLines = newText.isEmpty ? [] : newText.components(separatedBy: "\n")

        let diff = newLines.difference(from: oldLines)
        var removedIndices = Set<Int>()
        var insertedIndices = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removedIndices.insert(offset)
            case .insert(let offset, _, _): insertedIndices.insert(offset)
            }
        }

        var result: [DiffLine] = []
        var i = 0
        var j = 0
        var nextId = 0

        while i < oldLines.count || j < newLines.count {
            if i < oldLines.count && removedIndices.contains(i) {
                result.append(DiffLine(id: nextId, kind: .removed, oldLineNumber: i + 1, newLineNumber: nil, text: oldLines[i]))
                i += 1
                nextId += 1
            } else if j < newLines.count && insertedIndices.contains(j) {
                result.append(DiffLine(id: nextId, kind: .added, oldLineNumber: nil, newLineNumber: j + 1, text: newLines[j]))
                j += 1
                nextId += 1
            } else if i < oldLines.count && j < newLines.count {
                result.append(DiffLine(id: nextId, kind: .context, oldLineNumber: i + 1, newLineNumber: j + 1, text: newLines[j]))
                i += 1
                j += 1
                nextId += 1
            } else if i < oldLines.count {
                result.append(DiffLine(id: nextId, kind: .removed, oldLineNumber: i + 1, newLineNumber: nil, text: oldLines[i]))
                i += 1
                nextId += 1
            } else if j < newLines.count {
                result.append(DiffLine(id: nextId, kind: .added, oldLineNumber: nil, newLineNumber: j + 1, text: newLines[j]))
                j += 1
                nextId += 1
            }
        }
        return result
    }

    public static func toSideBySide(_ lines: [DiffLine]) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        var idx = 0
        var i = 0
        while i < lines.count {
            let line = lines[i]
            switch line.kind {
            case .header:
                rows.append(
                    SideBySideRow(
                        id: idx,
                        leftNumber: nil,
                        leftText: line.text,
                        leftKind: .header,
                        rightNumber: nil,
                        rightText: "",
                        rightKind: .header
                    )
                )
                idx += 1
                i += 1
            case .context:
                rows.append(
                    SideBySideRow(
                        id: idx,
                        leftNumber: line.oldLineNumber,
                        leftText: line.text,
                        leftKind: .context,
                        rightNumber: line.newLineNumber,
                        rightText: line.text,
                        rightKind: .context
                    )
                )
                idx += 1
                i += 1
            case .removed:
                var dels: [DiffLine] = []
                while i < lines.count && lines[i].kind == .removed {
                    dels.append(lines[i])
                    i += 1
                }
                var adds: [DiffLine] = []
                while i < lines.count && lines[i].kind == .added {
                    adds.append(lines[i])
                    i += 1
                }
                let pairCount = max(dels.count, adds.count)
                for k in 0..<pairCount {
                    let d = k < dels.count ? dels[k] : nil
                    let a = k < adds.count ? adds[k] : nil
                    rows.append(
                        SideBySideRow(
                            id: idx,
                            leftNumber: d?.oldLineNumber,
                            leftText: d?.text,
                            leftKind: d != nil ? .removed : .context,
                            rightNumber: a?.newLineNumber,
                            rightText: a?.text,
                            rightKind: a != nil ? .added : .context
                        )
                    )
                    idx += 1
                }
            case .added:
                rows.append(
                    SideBySideRow(
                        id: idx,
                        leftNumber: nil,
                        leftText: nil,
                        leftKind: .context,
                        rightNumber: line.newLineNumber,
                        rightText: line.text,
                        rightKind: .added
                    )
                )
                idx += 1
                i += 1
            }
        }
        return rows
    }

    private static func parseHunkHeader(_ header: String) -> (Int, Int)? {
        // Example: @@ -58,6 +58,8 @@
        let pattern = #"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)),
              let r1 = Range(match.range(at: 1), in: header),
              let r2 = Range(match.range(at: 2), in: header),
              let o = Int(header[r1]),
              let n = Int(header[r2]) else {
            return nil
        }
        return (o, n)
    }
}
