import Testing
@testable import GymCore

@Suite struct CSVTests {
    @Test func quotedFieldsWithCommasQuotesAndNewlines() {
        let text = "a,b,c\r\n1,\"two, too\",\"say \"\"hi\"\"\nthen go\"\n"
        #expect(CSV.parse(text) == [["a", "b", "c"], ["1", "two, too", "say \"hi\"\nthen go"]])
    }

    @Test func bomAndBlankLinesIgnored() {
        #expect(CSV.parse("\u{FEFF}x,y\n\n1,2") == [["x", "y"], ["1", "2"]])
    }

    @Test func writeRoundTrips() {
        let rows = [["Note", "n"], ["Left side 9, right 10", "1"], ["He said \"go\"", "2"], ["two\nlines", "3"]]
        #expect(CSV.parse(CSV.write(rows)) == rows)
    }

    @Test func tableReadsByNameAndTrims() {
        let t = CSVTable(text: "Reps,multiplier\n 6, 1.0\n")
        #expect(t.value("Reps", row: 0) == "6")
        #expect(t.value("multiplier", row: 0) == "1.0")
        #expect(t.value("Missing", row: 0) == "")
    }
}

@Suite struct Kinds {
    @Test func detectsEachFile() throws {
        #expect(CSVKind.detect(try fixture("chatgpt-test-plan.csv")) == .plan)
        #expect(CSVKind.detect("Date,Exercise,Reps,Weight(kg),Duration(s),Distance(m),Incline,Resistance,isWarmup,Note,multiplier\n") == .fitbodExport)
        #expect(CSVKind.detect("FormatVersion,Exercise,Aliases\n1,Row,\n") == .library)
        #expect(CSVKind.detect("hello") == .unknown)
        #expect(CSVKind.detect("{\\rtf1\\ansi FormatVersion,Exercise}") == .richText)
    }
}
