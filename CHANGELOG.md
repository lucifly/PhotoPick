# Changelog

These milestones describe local builds. Public release dates will be recorded when published.

## 2.5.3 · Build 41 · Unreleased

- Warn about keepers from other rounds, five-star photos and prior deliveries before moving rejects to Trash. Require explicit acknowledgment for these photos.
- Protect provisional survey marks on close, Escape and Command-W. Closing a survey keeps direct star ratings.
- Retain quarantined progress through another timestamp change. Check the Git index for missing Swift sources and tests before release.

## 2.5.2 · Build 40 · Unreleased

- Limit multi-image review to explicit grid selections and preserve the focused photo when opening a survey.
- Retain undo and redo for unaffected photos when another pass changes shared ratings or labels.
- Exclude unavailable files from round counts and keep their history for reconnection.
- Publish verified photos, sidecars and the delivery manifest together. Incomplete copies stay out of the delivery folder.

## 2.5.1 · Build 39 · Unreleased

- Archive affected progress across all rounds before isolating changed files. Restore confirmed records to their original round and generation, including skips and completed photos without flags.
- Check XMP ownership in the merged main and backup folders before copying. Recheck destination changes during import.

## 2.5.0 · Build 38 · Unreleased

- Show common shortcuts alongside the multi-image review controls. Full-screen hints fade after four seconds and return when the pointer reaches the top.

- Enter full-screen multi-image review with F or Control-Command-F. Move the pointer to the top for the toolbar, press Tab for all controls, or press Escape to return to the same survey.

- Multi-image review now arranges each page around the photo proportions and available space. The 2, 4, 6 and 9 photo controls still set the page size.

- Fix stretched portraits in multi-image review. Each pane now fits its own decoded preview and keeps its proportions while zooming and panning.

- Review scene, composition and color matches in separate tabs, including in multi-image review. Each tab has its own groups and navigation. Confirmed marks stay shared across tabs.

- Adjust composition and color matching with independent sliders and switches. Scene matching keeps its three presets. Existing settings map to the same thresholds on upgrade. Preferences follow the folder across passes. Regrouping uses the original scope and preserves confirmed marks and ratings.

- Find similar photos by composition or color distribution, even across different subjects. Duplicate detection and burst grouping keep their existing criteria.

- In the second pass, rating a single photo marks it reviewed and advances to the next unreviewed photo. Undo restores the rating and review status together.
- Keep the active pass and its progress when selecting All Photos. Reviewed photos no longer appear in the pending filter.

- Carry keepers forward with Command-Return. Each pass starts with fresh decisions and tracks its own flags, skipped images, comparison leaders and history. Ratings and color labels stay shared.
- Follow earlier keepers automatically or create a fixed pass from a filter. Limit automatic analysis and keeper exports to the active pass.
- Back up legacy pass records before migration. Only completed entries inherit existing library flags.

## 2.4.0 · Build 28 · Source preview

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
