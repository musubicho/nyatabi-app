import UIKit

extension NSAttributedString.Key {
    static let chatBlock = NSAttributedString.Key("chatBlock")
    static let chatLink = NSAttributedString.Key("chatLink")
}

enum ChatBlockStyle: Int {
    case quote, code, rule, tableHeader
}

enum ChatText {
    // A line break inside one block. "\n" would start a new paragraph and pick up the block spacing.
    static let lineBreak = "\u{2028}"

    static func plain(_ text: String, color: UIColor, traits: UITraitCollection) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font(.body, traits), .foregroundColor: color])
    }

    // On the accent-filled user bubble, markers, quotes and links take the text color; links are underlined so they still read as links.
    struct Palette {
        var text: UIColor
        var secondary: UIColor = .secondaryLabel
        var link: UIColor = .accent
    }

    static func markdown(_ markdown: String, color: UIColor, traits: UITraitCollection,
                         secondary: UIColor = .secondaryLabel, link: UIColor = .accent) -> NSAttributedString {
        let palette = Palette(text: color, secondary: secondary, link: link)
        let blocks = ChatMarkdownBlock.parse(markdown)
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            for paragraph in paragraphs(block, palette: palette, traits: traits, isLast: isLast) {
                result.append(paragraph)
            }
        }
        return result
    }

    static func copyable(_ text: String) -> String {
        text.replacingOccurrences(of: lineBreak, with: "\n")
    }

    private static func paragraphs(_ block: ChatMarkdownBlock, palette: Palette, traits: UITraitCollection, isLast: Bool) -> [NSAttributedString] {
        let body = font(.body, traits)
        let color = palette.text
        switch block {
        case .text(let text):
            return [paragraph(inline(text, font: body, palette: palette), isLast: isLast)]
        case .heading(let text):
            return [paragraph(inline(text, font: font(.headline, traits), palette: palette), isLast: isLast)]
        case .item(let marker, let depth, let text):
            let markerFont = UIFont.monospacedDigitSystemFont(ofSize: body.pointSize, weight: .regular)
            let line = NSMutableAttributedString(string: marker + "\t", attributes: [.font: markerFont, .foregroundColor: palette.secondary])
            line.append(inline(text, font: body, palette: palette))
            let indent = CGFloat(depth) * 16
            let text = indent + ceil((marker as NSString).size(withAttributes: [.font: markerFont]).width) + 6
            return [paragraph(line, isLast: isLast) { style in
                style.firstLineHeadIndent = indent
                style.headIndent = text
                style.tabStops = [NSTextTab(textAlignment: .left, location: text)]
            }]
        case .quote(let text):
            var quote = palette
            quote.text = palette.secondary
            return [paragraph(inline(text, font: body, palette: quote), block: .quote, isLast: isLast) { style in
                style.firstLineHeadIndent = 13
                style.headIndent = 13
            }]
        case .code(let code):
            let trimmed = code.hasSuffix("\n") ? String(code.dropLast()) : code
            let font = UIFont.monospacedSystemFont(ofSize: font(.callout, traits).pointSize, weight: .regular)
            let line = NSAttributedString(string: trimmed.replacingOccurrences(of: "\n", with: lineBreak), attributes: [.font: font, .foregroundColor: color])
            return [paragraph(line, block: .code, isLast: isLast) { style in
                style.firstLineHeadIndent = 10
                style.headIndent = 10
                style.tailIndent = -10
                style.paragraphSpacingBefore = Spacing.s
                style.paragraphSpacing = isLast ? Spacing.s : Spacing.s * 2
            }]
        case .table(let alignments, let rows):
            return table(alignments: alignments, rows: rows, palette: palette, traits: traits, isLast: isLast)
        case .rule:
            let line = NSAttributedString(string: " ", attributes: [.font: UIFont.systemFont(ofSize: 4)])
            return [paragraph(line, block: .rule, isLast: isLast)]
        }
    }

    private static func table(alignments: [NSTextAlignment], rows: [[AttributedString]], palette: Palette, traits: UITraitCollection, isLast: Bool) -> [NSAttributedString] {
        let regular = font(.subheadline, traits)
        let bold = UIFont.systemFont(ofSize: regular.pointSize, weight: .semibold)
        let cells = rows.enumerated().map { row, cells in
            cells.map { inline($0, font: row == 0 ? bold : regular, palette: palette) }
        }
        let columns = cells.map(\.count).max() ?? 0
        let widths = (0..<columns).map { column in
            cells.map { $0.indices.contains(column) ? ceil($0[column].size().width) : 0 }.max() ?? 0
        }
        var stops: [NSTextTab] = []
        var start: CGFloat = 0
        for column in 0..<columns {
            if column > 0 {
                let alignment = alignments.indices.contains(column) ? alignments[column] : .left
                let location = switch alignment {
                case .right: start + widths[column]
                case .center: start + widths[column] / 2
                default: start
                }
                stops.append(NSTextTab(textAlignment: alignment, location: location))
            }
            start += widths[column] + Spacing.m
        }
        return cells.enumerated().map { row, cells in
            let line = NSMutableAttributedString()
            for (column, cell) in cells.enumerated() {
                if column > 0 { line.append(NSAttributedString(string: "\t", attributes: [.font: regular])) }
                line.append(cell)
            }
            let lastRow = row == rows.count - 1
            let header = row == 0 && rows.count > 1
            return paragraph(line, block: header ? .tableHeader : nil, isLast: isLast && lastRow) { style in
                style.tabStops = stops
                style.paragraphSpacing = header ? 13 : (lastRow ? Spacing.s : 6)
                if isLast && lastRow { style.paragraphSpacing = 0 }
            }
        }
    }

    private static func paragraph(_ text: NSAttributedString, block: ChatBlockStyle? = nil, isLast: Bool,
                                  configure: (NSMutableParagraphStyle) -> Void = { _ in }) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        if !isLast {
            let tail = text.length > 0 ? text.attributes(at: text.length - 1, effectiveRange: nil) : [:]
            result.append(NSAttributedString(string: "\n", attributes: tail.filter { $0.key == .font }))
        }
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = isLast ? 0 : Spacing.s
        configure(style)
        let all = NSRange(location: 0, length: result.length)
        result.addAttribute(.paragraphStyle, value: style, range: all)
        if let block { result.addAttribute(.chatBlock, value: block.rawValue, range: all) }
        return result
    }

    private static func inline(_ text: AttributedString, font: UIFont, palette: Palette) -> NSAttributedString {
        let color = palette.text
        let result = NSMutableAttributedString()
        for run in text.runs {
            let string = String(text[run.range].characters).replacingOccurrences(of: "\n", with: lineBreak)
            let intent = run.inlinePresentationIntent ?? []
            var runFont = intent.contains(.code) ? UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.94, weight: .regular) : font
            var traits = runFont.fontDescriptor.symbolicTraits
            if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
            if intent.contains(.emphasized) { traits.insert(.traitItalic) }
            if traits != runFont.fontDescriptor.symbolicTraits, let descriptor = runFont.fontDescriptor.withSymbolicTraits(traits) {
                runFont = UIFont(descriptor: descriptor, size: 0)
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: runFont, .foregroundColor: color]
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.chatLink] = link
                attributes[.foregroundColor] = palette.link
                if palette.link == palette.text { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            }
            result.append(NSAttributedString(string: string, attributes: attributes))
        }
        return result
    }

    private static func font(_ style: UIFont.TextStyle, _ traits: UITraitCollection) -> UIFont {
        UIFont.appPreferredFont(forTextStyle: style, compatibleWith: traits)
    }
}
