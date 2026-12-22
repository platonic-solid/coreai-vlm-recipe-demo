# Upstream follow-up drafts

Pinned commit tested: `apple/coreai-models@3c4d33f5523b4163ad647cebf9922e472a9c374a`
(2026-12-22). macOS 27.4, Xcode 27.3, Apple M1 8 GB.

## Draft: `@Generable` / guided generation on `CoreAIVisionLanguageModel`

**Title:** `CoreAIVisionLanguageModel` rejects Foundation Models
`@Generable` (no guided generation in the VLM executor)

`CoreAIVisionLanguageModel` conforms to `LanguageModel`, and its public doc
comment shows `LanguageModelSession(model:)` plus an image `Attachment`.
However, the adapter's capabilities are `.vision` only:

`swift/Sources/CoreAILanguageModels/VLM/CoreAIVisionLanguageModel.swift:31`

```swift
public var capabilities: LanguageModelCapabilities {
    LanguageModelCapabilities([.vision])
}
```

and `CoreAIVLMExecutor.respond` builds prompts and streams tokens without
consulting `request.schema` (contrast the text adapter's
`respondConstrained` in `CoreAILanguageModel.swift`).

A minimal reproducer uses a Core AI-exported `Qwen3-VL-2B-Instruct` bundle
(`uv run coreai.vlm.export qwen3-vl --compression 4bit`; the export needs the
fix from issue #683) and:

```swift
@Generable
struct RecipeExtraction: Codable {
    var title: String
    var ingredients: [String]
    // ...
}

let model = try await CoreAIVisionLanguageModel(resourcesAt: bundleURL)
let session = LanguageModelSession(model: model)
let response = try await session.respond(
    generating: RecipeExtraction.self,
    options: GenerationOptions(maximumResponseTokens: 1000)
) {
    Attachment(image)
    "Transcribe this recipe photo into the requested fields..."
}
```

Calling `session.respond(generating:)` throws immediately:

> The selected model does not support guided generation. Consider trying again
> with a different model.

**Experiment that rules out a trivial capability fix:** changing the reported
capabilities to `[.vision, .guidedGeneration]` bypasses that error but does not
constrain decoding. The model produced an object with a key
`ingredient lines in source order` instead of `ingredients`, and Foundation
Models then threw:

> GeneratedContent does not contain a property 'ingredients'.

The VLM engines used by this bundle (`CoreAISequentialEngine` /
`CoreAIStaticShapeEngine`) report `supportsLogits == true`; the missing piece
is a constrained decoding path in the multimodal executor (or a schema-aware
route through the existing grammar strategy).

**Requested:** either support guided generation for `CoreAIVisionLanguageModel`
or document that `@Generable` is unsupported on VLM models. Supporting it would
make an image → typed JSON flow possible through the same `LanguageModelSession`
API already used for the custom text models in the WWDC26 demo.

**Reproducer:** https://github.com/platonic-solid/coreai-vlm-recipe-demo
(filed as [apple/coreai-models#690](https://github.com/apple/coreai-models/issues/690)).
Raw trace: [results/orange-4bit-generable-error.stderr.txt](https://github.com/platonic-solid/coreai-vlm-recipe-demo/blob/main/results/orange-4bit-generable-error.stderr.txt)
and [results/orange-4bit-fake-capability-error.stderr.txt](https://github.com/platonic-solid/coreai-vlm-recipe-demo/blob/main/results/orange-4bit-fake-capability-error.stderr.txt).

## Note for existing issue #683

Independently reproduced the 4-bit export failure with exactly the reported
`build_reference_inputs` key-order error. A three-method override on
`Qwen3VLForCausalLMEmbeddings` (`export_input_names`,
`build_reference_inputs`, `build_dynamic_shapes`) makes the export finish; the
patch is in this repo. One additional datapoint: on an 8 GB M1 the exported
4-bit bundle (2.7 GB) loads in ~7–10 s but degrades into repeated ingredient
lines; f16 (5.1 GB) is mostly accurate but takes ~325 s total on the same card.
