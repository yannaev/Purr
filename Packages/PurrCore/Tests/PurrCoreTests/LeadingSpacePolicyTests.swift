import Foundation
import Testing
@testable import PurrCore

@Suite("LeadingSpacePolicy")
struct LeadingSpacePolicyTests {
    @Test("Prepends space when cursor immediately follows punctuation or a letter")
    func prependsAfterPunctuationOrWord() {
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("."), continuingPreviousSessionInSameApp: false) == true)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character(","), continuingPreviousSessionInSameApp: false) == true)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("м"), continuingPreviousSessionInSameApp: false) == true)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character(")"), continuingPreviousSessionInSameApp: false) == true)
    }

    @Test("Does not prepend space at start of field or after whitespace, newline, or opening delimiter")
    func skipsAfterWhitespaceOrOpeningDelimiter() {
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .startOfField, continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character(" "), continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("\n"), continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("\t"), continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("("), continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("\""), continuingPreviousSessionInSameApp: true) == false)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .character("«"), continuingPreviousSessionInSameApp: true) == false)
    }

    @Test("Falls back to same-app continuation when AX cursor text is unavailable")
    func fallsBackWhenUnavailable() {
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .unavailable, continuingPreviousSessionInSameApp: true) == true)
        #expect(LeadingSpacePolicy.shouldPrependLeadingSpace(cursorContext: .unavailable, continuingPreviousSessionInSameApp: false) == false)
    }

    @Test("Does not detach leading punctuation when prepending space")
    func formatsLeadingPunctuationCleanly() {
        #expect(LeadingSpacePolicy.formatSegment("Потом", needsLeadingSpace: true) == " Потом")
        #expect(LeadingSpacePolicy.formatSegment(", а также", needsLeadingSpace: true) == ", а также")
        #expect(LeadingSpacePolicy.formatSegment("...да", needsLeadingSpace: true) == "...да")
        #expect(LeadingSpacePolicy.formatSegment("Потом", needsLeadingSpace: false) == "Потом")
    }
}
