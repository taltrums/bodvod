import BodVodCore
import Foundation

#if canImport(FoundationModels)
import FoundationModels

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct CoachReply {
    // First, so the model decides whether to answer before it writes anything.
    @Guide(description: "True only if the latest question is about fitness, training, exercise, recovery, sports nutrition, or the person's BodVod data.")
    var isAboutFitness: Bool
    @Guide(description: "A plain, modest answer under 120 words. Empty when isAboutFitness is false.")
    var answer: String
}
#endif

/// What the fitness chat gets back for one question.
enum CoachAnswer: Sendable, Equatable {
    case answer(String)
    case offTopic
    case failed
}

/// The fitness chat's use of Apple's on-device model.
///
/// Each question starts a fresh session with the standing rules, the person's data
/// and the last few lines of the chat. A fresh session keeps the small context from
/// overflowing in a long chat, and means nothing is carried between questions that
/// the app did not choose to send.
enum FitnessCoachAI {
    /// Why the chat can't run here, or `nil` when it can.
    static var unavailableReason: String? {
        #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available:
                    return nil
                case .unavailable(.appleIntelligenceNotEnabled):
                    return "The chat uses Apple Intelligence. Turn it on in the Settings app under Apple Intelligence & Siri, then come back."
                case .unavailable(.deviceNotEligible):
                    return "The chat needs an iPhone that supports Apple Intelligence. Everything else in BodVod works as usual."
                case .unavailable(.modelNotReady):
                    return "Apple's on-device model is still getting ready, usually while it downloads. Try again a little later."
                case .unavailable:
                    return "Apple's on-device model isn't available right now. Try again later."
                @unknown default:
                    return "Apple's on-device model isn't available right now. Try again later."
                }
            }
        #endif
        return "The chat needs an iPhone that supports Apple Intelligence, on iOS 26 or later. Everything else in BodVod works as usual."
    }

    static func reply(
        to question: String,
        history: [ChatMessage],
        context: FitnessChatContext
    ) async -> CoachAnswer {
        #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                guard case .available = SystemLanguageModel.default.availability else {
                    return .failed
                }
                let instructions = FitnessChatPolicy.instructions(context: context)
                do {
                    return try await ask(
                        FitnessChatPolicy.prompt(question: question, history: history),
                        instructions: instructions
                    )
                } catch let error as LanguageModelSession.GenerationError {
                    switch error {
                    case .guardrailViolation, .refusal:
                        // Apple's own safety check stopped it. Whatever was asked, the
                        // chat can't take it further.
                        return .offTopic
                    case .exceededContextWindowSize:
                        // A long chat: try once more with the question alone.
                        return (try? await ask(question, instructions: instructions)) ?? .failed
                    default:
                        return .failed
                    }
                } catch {
                    return .failed
                }
            }
        #endif
        return .failed
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private static func ask(_ prompt: String, instructions: String) async throws -> CoachAnswer {
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt, generating: CoachReply.self)
        let reply = response.content
        let text = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reply.isAboutFitness, !text.isEmpty else { return .offTopic }
        return .answer(text)
    }
    #endif
}

extension FitnessCoachAI {
    /// Whether to show the chat at all. Hidden only where it can never work, an older
    /// iOS or an iPhone without Apple Intelligence; a setting that is off or a model
    /// still downloading is explained inside the chat instead.
    static var isOffered: Bool {
        #if canImport(FoundationModels)
            if #available(iOS 26.0, macOS 26.0, *) {
                if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability {
                    return false
                }
                return true
            }
        #endif
        return false
    }
}
