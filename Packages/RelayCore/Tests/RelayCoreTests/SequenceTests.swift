import Testing
import RelayCore

@Suite struct SequenceTests {
    @Test func keepsTheFirstOfEachInOrder() {
        #expect([3, 1, 3, 2, 1].removingDuplicates() == [3, 1, 2])
        #expect([Int]().removingDuplicates() == [])
    }
}
