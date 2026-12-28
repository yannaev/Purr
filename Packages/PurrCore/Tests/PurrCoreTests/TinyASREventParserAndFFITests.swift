import CTinyASR
import Foundation
import Testing
@testable import PurrCore

@Suite("TinyASR FFI and Event Parser")
struct TinyASREventParserAndFFITests {
    @Test("Linked libtinyasr.a reports API version >= 10")
    func linkedLibraryVersion() {
        let version = TinyASREngine.libraryAPIVersion
        #expect(version >= 10)
    }

    @Test("Parses partial, commit, join, and eou JSON events accurately")
    func parseSessionEvents() throws {
        let json = """
        [
          {"type":"partial","open":[{"text":"Привет,","start":0.10,"end":0.40}],"tail":[{"text":"мир","start":0.41,"end":0.60}]},
          {"type":"commit","words":[{"text":"Привет,","start":0.10,"end":0.40},{"text":"мир!","start":0.41,"end":0.65}]},
          {"type":"eou","at":0.80,"p":0.950}
        ]
        """

        let events = try TinyASREventParser.parse(jsonString: json)
        #expect(events == [
            .partial("Привет, мир"),
            .committed("Привет, мир!")
        ])
    }

    @Test("Respects join=true without inserting extra spaces")
    func parseJoinedWords() throws {
        let json = """
        [
          {"type":"commit","words":[{"text":"Hello","start":0.0,"end":0.2},{"text":"\\n","start":0.2,"end":0.2,"join":true},{"text":"world","start":0.3,"end":0.5,"join":true}]}
        ]
        """

        let events = try TinyASREventParser.parse(jsonString: json)
        #expect(events == [.committed("Hello\nworld")])
    }

    @Test("Empty JSON array produces no events")
    func parseEmptyArray() throws {
        let events = try TinyASREventParser.parse(jsonString: "[]")
        #expect(events.isEmpty)
    }
}
