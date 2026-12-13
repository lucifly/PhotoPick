# Changelog

These milestones describe local builds. Public release dates will be recorded when published.

## 2.4.0 · Build 28 · Unreleased

- Use a versioned delivery manifest with relative paths and fixed failure categories. Preserve private import and recovery logs locally. Older exports are unchanged.
- Separate local previews from Developer ID releases. Check credentials, sign with the hardened runtime and a secure timestamp, require Apple notarization and validate the stapled app after extraction.

- Inspect active filters, file names, star counts, RAW count, estimated size and pending ratings in the export picker. A changed selection or rating invalidates the export plan.
- Optionally embed sidecar ratings into JPEG export copies while preserving XMP. Verify the exported copies and keep RAW originals unchanged.
- Load a smaller first page in RAW-heavy folders and reuse metadata during background loading.
- Preserve unrelated rating undo operations, the review scope and the current challenger when returning to review.

## 2.3.0

- Added exposure review, a second pass for difficult faces, comparison hints and five per-library ranking preferences.

## 2.2.0

- Added prefetching, paired-preview readiness checks, face alignment and temporary side swapping.

## 2.1.0

- Added re-entry for marked frames, group restart and up to 500 recent review decisions per library, including targeted restoration.

## 2.0.7

- Fixed stale pending-rating exports after undo, inherited progress on replacement files, cross-pass undo and loss of the provisional winner after a verified rating write.

## 2.0.0–2.0.6

- Introduced project folders, offline previews, verified import, rating synchronization, staged review, keyboard shortcuts and sequential comparisons.
