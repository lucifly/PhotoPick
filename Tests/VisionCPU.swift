#if PHOTO_PICK_TESTING && PHOTO_PICK_CPU_ONLY
import Vision
import CoreML
func useTestCPU(_ request: VNRequest) {
    guard let cpu = MLComputeDevice.allComputeDevices.first(where: {
        if case .cpu = $0 { return true }
        return false
    }) else { fatalError("CPU not available") }
    request.setComputeDevice(cpu, for: .main)
}
#endif
