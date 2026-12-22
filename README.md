# Core AI VLM recipe probe — Qwen3-VL 2B + Foundation Models on an 8 GB M1

**Status (2026-12-22): a negative result, with a reproducible harness.**

This is a small macOS command-line probe for Apple's new Core AI VLM stack. It
loads a Core AI export of `Qwen3-VL-2B-Instruct` through
`CoreAIVisionLanguageModel` and tries to get a typed recipe back from a photo
using Foundation Models' `LanguageModelSession`.

The interesting finding is a gap between the **text** and **vision** paths:
Apple's `CoreAILanguageModel` supports Foundation Models guided generation
(`@Generable`, JSON-schema constrained output), but at the pinned commit
`apple/coreai-models@3c4d33f` **`CoreAIVisionLanguageModel` advertises only
`.vision`**, not `.guidedGeneration`, and its executor ignores the generation
schema. Calling `session.respond(generating:)` therefore fails with:

> The selected model does not support guided generation.

The raw image→text path works, but is not a replacement for the current
MLX-VLM pipeline on this 8 GB M1. Details and exact measurements are below.

I also tested a one-line capability claim (`[.vision, .guidedGeneration]`).
That bypasses the initial gate but is not a fix: the executor still does not
constrain decoding, so the model emitted a key named
`"ingredient lines in source order"` instead of `"ingredients"`, and
Foundation Models rejected the result with
`GeneratedContent does not contain a property 'ingredients'`. Real guided
decoding must use the generation schema in the VLM executor (or route it
through xgrammar / the per-step logits path), not merely claim the capability.

## What is in this repo

- `Sources/coreai-vlm-recipe/coreai-vlm-recipe.swift` — tiny CLI using
  `CoreAIVisionLanguageModel`, `LanguageModelSession`, `Attachment(image)` and
  a `@Generable RecipeExtraction` type.
- `qwen3-vl-4bit-export.patch` — fixes the upstream Qwen3-VL quantized-export
  contract bug (also reported as
  [apple/coreai-models#683](https://github.com/apple/coreai-models/issues/683)).
- `results/` — the actual stdout/stderr files from the Orange Cake runs,
  including the looped 4-bit output and the much slower but mostly correct f16
  output. These are public-card tests, not household data.
- `Package.swift` — pins `apple/coreai-models` at `3c4d33f5523b4163ad647cebf9922e472a9c374a`.

## Requirements

- Apple silicon Mac, macOS 27.0+ and Xcode 27.0+ (tested: M1 8 GB, macOS 27.4,
  Xcode 27.3; `coreai-build` is present with full Xcode, **not** with just
  Command Line Tools).
- Python 3.11+ and `uv` for the Core AI Models exporter.
- Disk: 5.1 GB for the default f16 bundle, or 2.7 GB for the 4-bit decoder.
  No model files are checked in here.

## Reproduce

### 1. Export a Core AI bundle

```sh
git clone https://github.com/apple/coreai-models.git
cd coreai-models
uv sync
uv run coreai.vlm.export qwen3-vl --output-dir ./exports
```

This produces `exports/qwen3_vl_2b/` (text decoder, embedding, vision encoder,
tokenizer) with **448×448 images → 196 visual tokens**, f16 decoder and
4096-token max context.

To generate the 2.7 GB 4-bit variant on the pinned commit:

```sh
git apply /path/to/qwen3-vl-4bit-export.patch
uv run coreai.vlm.export qwen3-vl --compression 4bit \
  --output-dir ./exports-4bit --overwrite
```

The patch makes `Qwen3VLForCausalLMEmbeddings` override
`export_input_names`, `build_reference_inputs` and `build_dynamic_shapes` to
use `inputs_embeds` instead of the base class's `input_ids`. Without it the
4-bit export fails with a key-order error. Issue #683 already identifies the
same cause; this patch is an independent reproduction/fix.

### 2. Build and run the CLI

```sh
cd coreai-vlm-recipe-demo
swift build -c release

# Attempt the @Generable path (currently fails at the capability check):
./.build/release/coreai-vlm-recipe \
  ./exports-4bit/qwen3_vl_2b ../some-public-recipe.jpg

# Raw transcription path (this is what actually runs today):
./.build/release/coreai-vlm-recipe \
  ./exports-4bit/qwen3_vl_2b ../some-public-recipe.jpg \
  --raw --max-tokens 180 \
  --prompt "List only the ingredient lines..."
```

The CLI prints generated text on stdout and a JSON stats line on stderr.

## Measured on the public Orange Cake card (1021×617)

| Path | Load | Generate | Outcome |
| --- | ---: | ---: | --- |
| Core AI f16, "list ingredients" prompt | 103.9 s | 219.5 s | Most of the card correct (400°F, 40 min), but some lines repeated; total 324.7 s |
| Core AI **4-bit**, same "list ingredients" prompt | 7.9 s | 10.1 s | First ~5 ingredients right, then repeats “orange juice” dozens of times |
| Core AI **4-bit**, "what is the title?" | 7.1 s | 4.6 s | Correct: "Orange Cake" |
| Core AI **4-bit**, full transcription prompt, 800 tokens | 9.9 s | 38.4 s | Starts right, then repeats "1 cup orange juice" ~126× |
| `session.respond(generating: RecipeExtraction.self)` (4-bit) | — | — | **Fails:** "The selected model does not support guided generation." |
| Current MLX-VLM path (separate model server, 4-bit, dynamic image input) | — | 9.9 s cold | Good raw transcription; Apple FM then makes JSON in 6.6 s |

The f16 run's max process RSS was ~2.33 GB; 4-bit runs were ~1.3–2.6 GB.
The f16 load/generate time is the 8 GB memory-pressure effect; this is not a
useful mobile/on-device recipe path right now.

## What would need to change upstream

1. **Advertise and implement guided generation in `CoreAIVisionLanguageModel`.**
   The adapter has `.vision` only. The multimodal engines used here do
   support logits, so a schema-constrained path is plausible, but the VLM
   executor does not call the constrained decoding machinery.
2. **Make 4-bit VLM output reliable.** The compressed bundle exports, but the
   observed repeated-token collapse makes it unsuitable for exact recipe
   transcription. The vision encoder is still f16 in both bundles, so this is
   in the quantized text decoder path.
3. **Raise the effective image resolution for OCR.** 448×448 (196 tokens) is
   far below what the existing MLX-VLM route uses; f16 was mostly right on this
   card but repeated some lines, and smaller handwriting will be worse.
4. Upstream issues:
   - [apple/coreai-models#690](https://github.com/apple/coreai-models/issues/690)
     covers the missing guided generation (`.vision`-only capability and no
     schema-aware decoding) in `CoreAIVisionLanguageModel`.
   - [apple/coreai-models#683](https://github.com/apple/coreai-models/issues/683)
     covers the 4-bit `inputs_embeds` export failure.

## Practical conclusion

Keep asherai on **MLX-VLM → Apple FM** for now. Core AI's `LanguageModelSession`
custom-VLM story is promising and API-compatible, but at this commit it is not
yet the one-model typed-JSON path: the adapter's capability is vision-only and
the 4-bit VLM output is not reliable enough on 8 GB for recipe transcription.

Test image: Wikimedia Commons, “Orange cake – Handwritten”, by SJW, CC BY-SA
4.0. No household recipe was uploaded.
