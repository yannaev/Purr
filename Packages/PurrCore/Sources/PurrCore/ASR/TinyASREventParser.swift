import Foundation

/// Decodes JSON event arrays returned by `tinyasr_session_push` and `tinyasr_session_finish`.
public enum TinyASREventParser {
    private struct WordDTO: Decodable {
        let text: String
        let start: Double?
        let end: Double?
        let join: Bool?
    }

    private struct EventDTO: Decodable {
        let type: String
        let words: [WordDTO]?
        let open: [WordDTO]?
        let tail: [WordDTO]?
    }

    public static func parse(jsonString: String) throws -> [ASRStreamEvent] {
        guard let data = jsonString.data(using: .utf8), !data.isEmpty else {
            return []
        }

        let dtos = try JSONDecoder().decode([EventDTO].self, from: data)
        var events: [ASRStreamEvent] = []
        events.reserveCapacity(dtos.count)

        for dto in dtos {
            switch dto.type {
            case "commit", "replace":
                let text = joinWords(dto.words ?? [])
                if !text.isEmpty {
                    events.append(.committed(text))
                }
            case "partial":
                let combined = (dto.open ?? []) + (dto.tail ?? [])
                let text = joinWords(combined)
                events.append(.partial(text))
            case "eou":
                // Handled implicitly via subsequent commit events from TinyASR.
                break
            default:
                break
            }
        }

        return events
    }

    private static func joinWords(_ words: [WordDTO]) -> String {
        var result = ""
        for (index, word) in words.enumerated() {
            if index > 0 && word.join != true {
                result.append(" ")
            }
            result.append(word.text)
        }
        return result
    }
}
