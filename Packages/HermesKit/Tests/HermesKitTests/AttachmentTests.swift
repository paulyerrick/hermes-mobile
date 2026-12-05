import Foundation
import Testing

@testable import HermesKit

/// Sending pictures and files, and reading them back out of stored messages.
@MainActor
@Suite struct AttachmentTests {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    func transport() -> FakeTransport {
        let transport = ChatSessionTests().attachedTransport()
        transport.on("image.attach_bytes", result: [
            "attached": true, "path": "/hermes/images/upload_1.png", "count": 1, "text": "[User attached image: upload_1.png]",
        ])
        transport.on("file.attach", result: [
            "attached": true, "name": "notes.pdf", "path": "/hermes/attachments/notes.pdf",
            "ref_path": "attachments/notes.pdf", "ref_text": "@file:attachments/notes.pdf", "uploaded": true,
        ])
        transport.on("image.detach", result: ["detached": true, "count": 0])
        return transport
    }

    @Test func picturesAndFilesAreStagedBeforeThePrompt() async throws {
        let transport = transport()
        let (chat, _) = ChatSessionTests().makeChat(transport)
        await chat.load()

        let preview = Data([1, 2, 3])
        await chat.send("What is this?", attachments: [
            OutgoingAttachment(kind: .image, name: "shot.png", mimeType: "image/png", data: Self.png, preview: preview),
            OutgoingAttachment(kind: .file, name: "notes.pdf", mimeType: "application/pdf", data: Data("pdf".utf8)),
        ])

        #expect(transport.calls.map(\.method).filter { $0 != "approval.pending" } == [
            "session.resume", "image.attach_bytes", "file.attach", "prompt.submit",
        ])
        let image = try #require(transport.calls(to: "image.attach_bytes").first)
        #expect(image["session_id"].stringValue == "rt")
        #expect(image["filename"].stringValue == "shot.png")
        #expect(image["content_base64"].stringValue == "data:image/png;base64,\(Self.png.base64EncodedString())")
        let file = try #require(transport.calls(to: "file.attach").first)
        #expect(file["name"].stringValue == "notes.pdf")
        #expect(file["data_url"].stringValue == "data:application/pdf;base64,\(Data("pdf".utf8).base64EncodedString())")
        #expect(transport.calls(to: "prompt.submit") == [["session_id": "rt", "text": "What is this?\n\n@file:attachments/notes.pdf"]])

        let sent = try #require(chat.items.last?.userMessage)
        #expect(sent.text == "What is this?")
        #expect(sent.delivery == .sent)
        #expect(sent.attachments == [
            MessageAttachment(kind: .image, name: "shot.png", preview: preview), MessageAttachment(kind: .file, name: "notes.pdf"),
        ])
    }

    @Test func aPictureAloneIsSentWithHermesOwnNote() async throws {
        let transport = transport()
        let (chat, _) = ChatSessionTests().makeChat(transport)
        await chat.load()

        await chat.send("  ", attachments: [OutgoingAttachment(kind: .image, name: "shot.png", mimeType: "image/png", data: Self.png)])
        #expect(transport.calls(to: "prompt.submit") == [["session_id": "rt", "text": "[User attached image: upload_1.png]"]])
        #expect(chat.items.last?.userMessage?.text == "")
    }

    @Test func nothingAtAllIsNotSent() async {
        let transport = transport()
        let (chat, _) = ChatSessionTests().makeChat(transport)
        await chat.load()
        await chat.send("   ")
        #expect(transport.calls(to: "prompt.submit").isEmpty)
    }

    @Test func aRefusedPromptTakesBackItsPictures() async throws {
        let transport = transport()
        transport.on("prompt.submit") { _ in throw HermesError.rpc(code: 4009, message: "session busy") }
        let (chat, _) = ChatSessionTests().makeChat(transport)
        await chat.load()

        await chat.send("Look", attachments: [OutgoingAttachment(kind: .image, name: "shot.png", mimeType: "image/png", data: Self.png)])
        #expect(transport.calls(to: "image.detach") == [["session_id": "rt", "path": "/hermes/images/upload_1.png"]])
        guard case .failed = chat.items.last?.userMessage?.delivery else {
            Issue.record("the message should be marked failed")
            return
        }
    }

    @Test func aFileHermesCannotTakeFailsTheMessage() async throws {
        let transport = transport()
        transport.on("file.attach") { _ in throw HermesError.rpc(code: 5028, message: "write failed") }
        let (chat, _) = ChatSessionTests().makeChat(transport)
        await chat.load()

        await chat.send("Read this", attachments: [OutgoingAttachment(kind: .file, name: "a.txt", mimeType: "text/plain", data: Data("a".utf8))])
        #expect(transport.calls(to: "prompt.submit").isEmpty)
        guard case .failed = chat.items.last?.userMessage?.delivery else {
            Issue.record("the message should be marked failed")
            return
        }
    }

    // MARK: Stored messages

    @Test func markersInAStoredMessageBecomeAttachments() {
        let stored = UserMessage(stored: """
            Will this work as an external drive?

            [Image attached at: /Users/me/.hermes/cache/native-inputs/abc123.jpg]
            @file:attachments/report.pdf
            @file:"attachments/two words.docx"
            """)
        #expect(stored.text == "Will this work as an external drive?")
        #expect(stored.attachments == [
            MessageAttachment(kind: .image, name: "abc123.jpg"),
            MessageAttachment(kind: .file, name: "report.pdf"),
            MessageAttachment(kind: .file, name: "two words.docx"),
        ])
    }

    @Test func otherMarkerShapes() {
        #expect(UserMessage(stored: "[User attached image: upload_1.png]") == UserMessage(text: "", attachments: [.init(kind: .image, name: "upload_1.png")]))
        #expect(UserMessage(stored: "[User attached PDF: deck.pdf (3 page(s))]").attachments == [.init(kind: .file, name: "deck.pdf")])
        #expect(UserMessage(stored: "[User attached file: /tmp/x/notes.txt]\nsee this").attachments == [.init(kind: .file, name: "notes.txt")])
    }

    @Test func ordinaryTextIsLeftAlone() {
        let text = "Use @file:notes.txt in a sentence, and [Image attached at: inline] mid-line."
        #expect(UserMessage(stored: text) == UserMessage(text: text))
    }
}
