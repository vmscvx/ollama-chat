import Testing
import UIKit

struct RunnerTests {
  @Test func declaresPurposesForOllamaAndPhotoAccess() {
    for key in ["NSLocalNetworkUsageDescription", "NSCameraUsageDescription", "NSPhotoLibraryUsageDescription"] {
      let purpose = Bundle.main.object(forInfoDictionaryKey: key) as? String
      #expect(purpose?.isEmpty == false)
    }
  }
}
