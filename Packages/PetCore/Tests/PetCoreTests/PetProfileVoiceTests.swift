import XCTest
import Yams
@testable import PetCore

final class PetProfileVoiceTests: XCTestCase {
    func testLegacyRosterKeepsGlobalVoiceFallback() throws {
        let legacy = """
        active: taffy
        pets:
          - id: taffy
            name: Taffy
            asset_prefix: taffy
            persona:
              name: Taffy
              system_prompt: hello
            voice_backend: hybrid_taffy
        """
        let pet = try YAMLDecoder().decode(PetRoster.self, from: legacy).activeProfile
        XCTAssertNil(pet?.elevenLabsVoiceID)
        XCTAssertEqual(pet?.resolvedVoiceBackend, "hybrid_taffy")
    }

    func testPerPetVoiceIDRoundTrips() throws {
        let pet = PetProfile(id: "doro", name: "Doro", assetPrefix: "doro",
                             persona: .default, elevenLabsVoiceID: "doro-voice")
        let roster = PetRoster(active: "doro", pets: [pet])
        let restored = try YAMLDecoder().decode(PetRoster.self, from: YAMLEncoder().encode(roster))
        XCTAssertEqual(restored.activeProfile?.elevenLabsVoiceID, "doro-voice")
    }
}
