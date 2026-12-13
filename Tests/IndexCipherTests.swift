import Foundation

@main
struct IndexCipherTests {
    static func main() throws {
        let key = IndexCipher.generate()
        let data = Data("foto dan folder 📷".utf8)
        let sealed = try IndexCipher.seal(data, using: key)
        let second = try IndexCipher.seal(data, using: key)
        let plain = try IndexCipher.open(sealed, using: key)
        precondition(plain == data && sealed != second)
        precondition((try? IndexCipher.open(sealed, using: IndexCipher.generate())) == nil)
        precondition((try? IndexCipher.key("invalid")) == nil)
        for offset in [0, 6, sealed.count - 1] {
            var broken = sealed
            broken[offset] ^= 1
            precondition((try? IndexCipher.open(broken, using: key)) == nil)
        }
        print("IndexCipher tests passed")
    }
}
