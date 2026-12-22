import CoreAILanguageModels
import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import Darwin

@Generable
struct RecipeExtraction: Codable {
    var title: String
    var attribution: String
    var ingredients: [String]
    var instructions: [String]
    var temperature: String
    var bakeTime: String
    var notes: String
}

let defaultPrompt = """
Transcribe this recipe photo into the requested fields. Return the title,
attribution, ingredient lines in source order, instructions in source order,
oven temperature, bake time and notes. Copy the source text as exactly as
possible, including awkward wording. Do not invent missing quantities, units,
temperatures or times. Use an empty string or empty array when a field is
absent or not clearly readable.
"""

let defaultTranscriptionPrompt = """
Transcribe every visible line of this recipe card exactly as written. Keep the
original line breaks and spelling. Do not correct, summarize or guess.
"""

func usage() -> Never {
    FileHandle.standardError.write(
        Data("""
        usage: coreai-vlm-recipe <bundle-dir> <image> [--raw] [--prompt TEXT]

          default   LanguageModelSession.respond(generating: RecipeExtraction.self)
          --raw     plain text response (transcription)

        The first output line is a JSON statistics object on stderr. The recipe is
        printed as JSON on stdout (or as plain text with --raw).

        """.utf8)
    )
    exit(2)
}

func loadImage(_ path: String) throws -> CGImage {
    let url = URL(fileURLWithPath: path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw NSError(domain: "coreai-vlm-recipe", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Cannot read image: \(path)"])
    }
    return image
}

func writeStats(_ stats: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: stats, options: [.sortedKeys]) else {
        return
    }
    FileHandle.standardError.write(data)
    FileHandle.standardError.write(Data("\n".utf8))
}

@main
struct CoreAIVLMRecipeCLI {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2 else { usage() }
        let bundleURL = URL(fileURLWithPath: args.removeFirst())
        let imageURL = URL(fileURLWithPath: args.removeFirst())
        var raw = false
        var prompt = defaultPrompt
        var maxTokens = 800
        while !args.isEmpty {
            switch args.removeFirst() {
            case "--raw":
                raw = true
                prompt = defaultTranscriptionPrompt
            case "--prompt":
                guard !args.isEmpty else { usage() }
                prompt = args.removeFirst()
            case "--max-tokens":
                guard !args.isEmpty, let value = Int(args.removeFirst()) else { usage() }
                maxTokens = value
            default:
                usage()
            }
        }

        do {
            let image = try loadImage(imageURL.path)
            let loadStart = Date()
            let model = try await CoreAIVisionLanguageModel(resourcesAt: bundleURL)
            let loadSeconds = Date().timeIntervalSince(loadStart)
            let session = LanguageModelSession(model: model)
            let generationStart = Date()

            var stats: [String: Any] = [
                "load_seconds": loadSeconds,
                "mode": raw ? "raw" : "generable",
            ]

            if raw {
                let response = try await session.respond(
                    options: GenerationOptions(maximumResponseTokens: maxTokens)
                ) {
                    Attachment(image)
                    prompt
                }
                stats["response_seconds"] = Date().timeIntervalSince(generationStart)
                let out = Data((response.content + "\n").utf8)
                writeStats(stats)
                FileHandle.standardOutput.write(out)
            } else {
                let response = try await session.respond(
                    generating: RecipeExtraction.self,
                    options: GenerationOptions(maximumResponseTokens: maxTokens)
                ) {
                    Attachment(image)
                    prompt
                }
                stats["response_seconds"] = Date().timeIntervalSince(generationStart)
                let out = try JSONEncoder().encode(response.content)
                writeStats(stats)
                FileHandle.standardOutput.write(out)
                FileHandle.standardOutput.write(Data("\n".utf8))
            }
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(1)
        }
    }
}
