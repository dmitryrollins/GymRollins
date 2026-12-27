import Foundation
import Testing
@testable import GymRollins

/// The bundled `CREDITS.md` (Settings → Credits) and the third-party license files it points to. MIT data and code
/// ship with their copyright notice and license text, so a license file the credits name must be in the bundle.
@Suite struct CreditsLicenseFilesTests {
    private func bundledText(_ name: String, _ ext: String) throws -> String {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: ext), "\(name).\(ext) isn't bundled")
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func everyLicenseFileTheCreditsNameIsBundled() throws {
        let credits = try bundledText("CREDITS", "md")
        let named = credits.matches(of: /License: (\S+\.txt) in the app bundle/).map { String($0.output.1) }
        #expect(named.contains("exercises-dataset-LICENSE.txt"))
        #expect(named.contains("body-highlighter-LICENSE.txt"))
        #expect(named.contains("talktofit-3d-LICENSE.txt"))
        #expect(named.contains("gym3d-LICENSE.txt"))
        for file in named {
            #expect(Bundle.main.url(forResource: file, withExtension: nil) != nil, "\(file) isn't bundled")
        }
    }

    @Test func exerciseDataShipsItsMITNotice() throws {
        let notice = "Copyright (c) 2026 Hasan Emir Yıldırım"
        let license = try bundledText("exercises-dataset-LICENSE", "txt")
        #expect(license.hasPrefix("MIT License"))
        #expect(license.contains(notice))
        #expect(try bundledText("CREDITS", "md").contains(notice))
    }

    /// The 3D library asks for its own notice, and for gym3d's wherever the gym machines ship.
    @Test(arguments: [("talktofit-3d-LICENSE", "Copyright (c) 2026 Mustafa Cihat Aykaş"),
                      ("gym3d-LICENSE", "Copyright (c) 2026 devteamdrew")])
    func exercises3DShipTheirMITNotices(file: String, notice: String) throws {
        let license = try bundledText(file, "txt")
        #expect(license.hasPrefix("MIT License"))
        #expect(license.contains(notice))
        #expect(try bundledText("CREDITS", "md").contains(notice))
    }

    @Test func the3DCreditSaysWhatItIsAndWhereItComesFrom() throws {
        let credits = try bundledText("CREDITS", "md")
        let line = try #require(credits.split(separator: "\n").first { $0.hasPrefix("- 3D exercises:") })
        let commit = try #require(Exercise3DManifest.bundled()).commit
        #expect(line.contains("commit \(commit)"), "the credit names the commit the files come from")
        #expect(line.contains("gym3d"))
        #expect(line.contains("made by computer, not recorded from a person"))
        #expect(line.contains("downloaded from jsDelivr"))
    }

    /// openGym only inspired the data model and naming; the credit mustn't read as if its AGPL code ships.
    @Test func openGymCreditSaysNoneOfItsCodeShips() throws {
        let credits = try bundledText("CREDITS", "md")
        #expect(credits.contains("No openGym code or data is included."))
        #expect(!credits.contains("AGPL"))
    }
}
