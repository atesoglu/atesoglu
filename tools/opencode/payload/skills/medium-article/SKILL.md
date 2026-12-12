---
name: Medium Article
description: Turn a technical book or document into a publication-ready long-form Medium article with a clear thesis and systems-level analysis.
---

# Medium Article

Use this skill when asked to turn a book, PDF, or set of notes into a
publication-ready Medium-style article. Confirm the workspace and target file
before writing.

## Workflow

1. Read the target document completely from the agreed workspace, normally
   `./medium/unprocessed/`. If no workspace is supplied, use `./medium/`.
2. Extract the central mental models, architectural assumptions, trade-offs, and
   failure boundaries. Do not invent benchmarks or claims absent from the source.
3. Choose one defensible, non-obvious thesis and build a single narrative arc:
   hook, reconstructed model, constraint deep-dive, failure scenario, and
   architectural implications.
4. Write at least 1,500 words of prose-first analysis. Use bullets only for raw
   specifications. Avoid generic headers, source labels, and "top 10" framing.
5. Integrate at most four relevant systems laws by explaining their mechanism in
   this specific system, not by name-dropping them.
6. Save the result to `./medium/to-be-reviewed/[Book-Title]-yyyyMMdd.md`, using
   the actual date and a filesystem-safe title.
7. Move the processed source from `unprocessed/` to `processed/` only after the
   article is written successfully. Report both paths.

## Output contract

- Article title and subtitle
- Saved article path
- Source path and move status
- Thesis and systems laws used
- Any source limitations or unverified claims
