import Foundation

@main
struct ChannelBackupTests {
    static func main() throws {
        func pin(_ name: String, caption: String = "", size: Int64 = 1024) throws -> ChannelPin {
            let object: [String: Any] = [
                "message_id": 99, "caption": caption,
                "document": ["file_name": name, "file_id": "document", "file_size": size] as [String: Any]
            ]
            return try JSONDecoder().decode(ChannelPin.self, from: JSONSerialization.data(withJSONObject: object))
        }
        precondition((try? ChannelPin.resolve(nil)) == nil)
        precondition((try? ChannelPin.resolve(pin("photo.jpg"))) == nil)
        precondition((try? ChannelPin.resolve(pin("random.cvbackup"))) == nil)
        precondition((try? ChannelPin.resolve(pin("CloudVault-1.cvbackup", size: ChannelPin.limit + 1))) == nil)
        precondition((try? ChannelPin.resolve(pin("CloudVault-1.cvbackup", size: 1))) == nil)
        let renamed = try ChannelPin.resolve(pin("indeks.CVBACKUP", caption: "#CloudVaultIndex • date"))
        precondition(renamed.fileId == "document")
        let signedPin = try pin("CloudVault-99.cvbackup")
        func record(_ n: Int, _ channel: Int64 = -100, _ bot: Int64 = 1, size: Int64 = 400) -> IndexReference {
            IndexReference(channel: channel, bot: bot, message: n,
                           document: .init(fileId: "file-\(n)", fileName: "CloudVault-\(n).cvbackup", fileSize: size))
        }
        let entries = [record(105, -200), record(104, -100, 2), record(103, size: ChannelPin.limit + 1),
                       record(99), record(100), record(100)] + (90...98).map { record($0) }
        let stored = try JSONDecoder().decode([IndexReference].self, from: JSONEncoder().encode(entries))
        let recent = IndexReference.recent(stored, channel: -100, bot: 1, pin: signedPin)
        precondition(recent.map(\.message) == [100, 99, 98, 97, 96, 95, 94])
        precondition(recent[1].document.fileId == "document")
        precondition(IndexReference.recent(stored, channel: -999, bot: 1, pin: nil).isEmpty)
        enum Interrupted: Error { case write }
        var history: String?
        var active = "original"
        do {
            try AutomaticKeyRotation.save("new", current: active, history: history) { slot, value, _ in
                if slot == .current { throw Interrupted.write }
                history = value
            }
            preconditionFailure("Expected a failed key update")
        } catch Interrupted.write {}
        precondition(active == "original" && history != nil)
        try AutomaticKeyRotation.save("new", current: active, history: history) { slot, value, replacing in
            precondition(slot == .current && replacing)
            active = value
        }
        let preserved = try JSONDecoder().decode([String].self, from: Data(history!.utf8))
        precondition(active == "new" && preserved == ["original"])
        try AutomaticKeyRotation.save(active, current: active, history: history) { _, _, _ in
            preconditionFailure("Unchanged keys must not be rewritten")
        }
        do {
            try AutomaticKeyRotation.save("other", current: active, history: history) { slot, _, _ in
                precondition(slot == .history)
                throw Interrupted.write
            }
            preconditionFailure("Expected a failed history write")
        } catch Interrupted.write {}
        let old = ChannelPin.rotation(Array(1...8), protecting: 1)
        precondition(old.retire == 2 && old.keep == [1,3,4,5,6,7,8])
        let new = ChannelPin.rotation(Array(1...8), protecting: 8)
        precondition(new.retire == 1 && new.keep.count == 7)
        precondition(ChannelPin.rotation([1,2], protecting: 2).retire == nil)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = try BackupKeyMode.automatic.resolve(manual: nil, token: "test", channel: -100, bot: 1)
        let data = Data(#"{"version":1,"channel":-100,"bot":1}"#.utf8)
        let sealed = try IndexCipher.seal(data, using: key)
        let doc = try ChannelPin.resolve(pin("CloudVault-100.cvbackup", size: Int64(sealed.count)))
        try sealed.write(to: file)
        let recovered = try ChannelPin.read(file, document: doc)
        let plain = try IndexCipher.open(recovered, using: key)
        precondition(plain == data)
        let wrong = try BackupKeyMode.automatic.resolve(manual: nil, token: "test", channel: -999, bot: 1)
        precondition((try? IndexCipher.open(recovered, using: wrong)) == nil)
        precondition((try? ChannelPin.read(file, document: renamed)) == nil)
        try Data(repeating: 0, count: sealed.count).write(to: file)
        precondition((try? ChannelPin.read(file, document: doc)) == nil)
        print("Channel discovery, archive verification, size limits and protected rotation passed")
    }
}
