import Foundation
import Vision
import FoundationModels

/// What the iPhone answers by itself, free and without any network.
enum OnDevice {
    /// The text visible in a picture (Apple Vision).
    static func readText(_ jpeg: Data) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["fr-FR", "en-US"]
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(data: jpeg).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.isEmpty ? nil : lines.joined(separator: " ")
        }.value
    }

    /// Apple's on-device model. It only exists on compatible iPhones with Apple Intelligence on.
    static var modelAvailable: Bool {
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { return false }
        return model.supportsLocale(Locale(identifier: "fr_FR"))
    }

    static var modelStatus: String {
        switch SystemLanguageModel.default.availability {
        case .available: return modelAvailable ? "Disponible" : "Français non pris en charge"
        case .unavailable(.deviceNotEligible): return "iPhone non compatible"
        case .unavailable(.modelNotReady): return "En cours de téléchargement"
        default: return "Active Apple Intelligence"
        }
    }

    /// A short answer from the on-device model, nil when it cannot give one.
    static func answer(_ question: String) async -> String? {
        guard modelAvailable else { return nil }
        let session = LanguageModelSession(instructions: """
            Tu es Argos, un assistant vocal. Réponds en français, en une ou deux phrases courtes, sans liste ni emoji. \
            Tu n'as ni Internet ni images. Si tu ne sais pas, dis-le.
            """)
        return try? await session.respond(to: question).content
    }
}
