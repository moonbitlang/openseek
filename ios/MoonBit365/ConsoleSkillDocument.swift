import SwiftUI

struct ConsoleSkillDocument: View {
    struct Block {
        let text: AttributedString
        let intent: PresentationIntent?

        var marker: String? {
            var number: Int?
            for component in intent?.components ?? [] {
                switch component.kind {
                case .listItem(let ordinal): number = ordinal
                case .orderedList: return number.map { "\($0)." }
                case .unorderedList: return "•"
                case .blockQuote: return "│"
                default: continue
                }
            }
            return nil
        }
    }

    let blocks: [Block]

    init(markdown: String) {
        // Text draws inline styles. Foundation's block intents carry the
        // paragraph boundaries, heading levels and fenced code separately.
        guard var parsed = try? AttributedString(markdown: markdown) else {
            blocks = [Block(text: AttributedString(markdown), intent: nil)]
            return
        }
        for (url, range) in parsed.runs[\.link] {
            if let url, url.host == nil || !["http", "https"].contains(url.scheme?.lowercased()) {
                parsed[range].link = nil
            }
        }
        blocks = parsed.runs[\.presentationIntent].map { intent, range in
            Block(text: AttributedString(parsed[range]), intent: intent)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { index in
                let block = blocks[index]
                HStack(alignment: .firstTextBaseline) {
                    if let marker = block.marker {
                        Text(verbatim: marker).foregroundStyle(.secondary)
                    }
                    switch block.intent?.components.first?.kind {
                    case .header(let level):
                        Text(block.text).font(level == 1 ? .title2 : level == 2 ? .title3 : .headline)
                            .bold().accessibilityAddTraits(.isHeader)
                    case .codeBlock:
                        ScrollView(.horizontal) {
                            Text(block.text).font(.callout.monospaced()).padding(10)
                        }
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    case .thematicBreak:
                        Divider()
                    default:
                        Text(block.text)
                    }
                }
            }
        }
        .textSelection(.enabled)
    }
}
