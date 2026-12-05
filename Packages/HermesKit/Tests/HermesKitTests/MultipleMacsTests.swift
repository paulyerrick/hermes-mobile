import Foundation
import Testing

@testable import HermesKit

/// Several paired Macs: telling them apart, and recognising a re-pair of one.
@Suite struct MultipleMacsTests {
    let studio = HermesConnection(name: "Mac Studio", baseURLs: [URL(string: "http://100.64.0.1:9797")!], token: "one")
    let laptop = HermesConnection(name: "MacBook", baseURLs: [URL(string: "http://100.64.0.2:9797")!], token: "two")

    @Test func distinctNamesKeepUniqueNamesAsTheyAre() {
        let names = HermesConnection.distinctNames(for: [studio, laptop])
        #expect(names[studio.id] == "Mac Studio")
        #expect(names[laptop.id] == "MacBook")
    }

    @Test func sharedNamesGetTheirAddress() {
        let other = HermesConnection(name: "mac studio ", baseURLs: [URL(string: "http://100.64.0.9:9797")!], token: "three")
        let names = HermesConnection.distinctNames(for: [studio, laptop, other])
        #expect(names[studio.id] == "Mac Studio (100.64.0.1)")
        #expect(names[other.id] == "mac studio  (100.64.0.9)")
        #expect(names[laptop.id] == "MacBook")
    }

    @Test func sharedNameAndAddressAreNumbered() {
        let twin = HermesConnection(name: "Mac Studio", baseURLs: studio.baseURLs, token: "other")
        let names = HermesConnection.distinctNames(for: [studio, twin])
        #expect(names[studio.id] == "Mac Studio (100.64.0.1)")
        #expect(names[twin.id] == "Mac Studio (100.64.0.1) 2")
    }

    @Test func pairingAnotherMacAddsItAndSelectsIt() {
        var saved = SavedConnections()
        saved.upsert(studio)
        let id = saved.upsert(laptop)
        #expect(id == laptop.id)
        #expect(saved.connections.map(\.name) == ["Mac Studio", "MacBook"])
        #expect(saved.selectedID == laptop.id)
        #expect(saved.existing(matching: laptop)?.id == laptop.id)
        #expect(saved.existing(matching: HermesConnection(name: "New", baseURLs: [URL(string: "http://10.0.0.1")!], token: "x")) == nil)
    }

    @Test func theSameInstallIsRecognisedByItsID() {
        var saved = SavedConnections()
        var known = studio
        known.installID = "install-1"
        saved.upsert(known)
        saved.upsert(laptop)

        // The same Mac paired again under an address it did not have before.
        let again = HermesConnection(
            name: "Mac Studio", baseURLs: [URL(string: "http://studio.local:9797")!], token: "rotated", installID: "install-1")
        let id = saved.upsert(again)
        #expect(id == studio.id)
        #expect(saved.connections.count == 2)
        #expect(saved.connections.first?.token == "rotated")
    }

    @Test func aRePairKeepsTheInstallIDItHadLearned() {
        var saved = SavedConnections()
        saved.upsert(studio)
        saved.recordInstallID("install-1", for: studio.id)
        saved.upsert(HermesConnection(name: "Mac Studio", baseURLs: studio.baseURLs, token: "rotated"))
        #expect(saved.connections.first?.installID == "install-1")
    }

    @Test func recordingAnInstallIDFindsDuplicates() {
        var saved = SavedConnections()
        saved.upsert(studio)
        saved.upsert(laptop)
        #expect(saved.recordInstallID("install-1", for: studio.id).isEmpty)
        #expect(saved.recordInstallID("install-1", for: laptop.id) == [studio.id])
        #expect(saved.recordInstallID("install-2", for: UUID()).isEmpty, "an unknown id changes nothing")
    }

    @Test func connectionsSavedBeforeInstallIDsStillDecode() throws {
        let old = #"{"connections": [{"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "name": "Mac", "baseURLs": ["http://100.64.0.1:9797"], "token": "t"}], "selectedID": "6F9619FF-8B86-D011-B42D-00C04FC964FF"}"#
        let saved = try JSONDecoder().decode(SavedConnections.self, from: Data(old.utf8))
        #expect(saved.selected?.name == "Mac")
        #expect(saved.selected?.installID == nil)
    }

    @Test func sessionRowsCanBeMarkedWithTheirMac() throws {
        let row = try JSONDecoder().decode(SessionSummary.self, from: Data(#"{"id": "s1", "hidden": true}"#.utf8))
        #expect(row.instanceID == nil)
        #expect(row.hidden)
        let marked = row.from(instance: studio.id)
        #expect(marked.instanceID == studio.id)
        #expect(marked.id == row.id)
        #expect(marked != row)
    }
}
