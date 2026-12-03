# Learnings

## [LRN-20261120-001] best_practice

**Priority**: medium
**Status**: resolved
**Area**: frontend

### Summary
Measure shared artwork in the shell coordinate system and capture safe-area padding outside SafeArea.

### Details
SafeArea removes padding from descendant MediaQuery values. Reading padding in the nested artwork builder left the cover displaced at the collapsed endpoint. Capture the outer page padding, apply it to the destination, and subtract it when converting the animated rectangle back to stage coordinates. Anchor the cover to the same vertical container path to keep it inside the clipping surface.

### Verification
Two widget tests sample expanded and compact docks, nonzero safe-area padding, interrupted motion, and exact landing bounds.

### Metadata
- Related Files: lib/ui/now_playing.dart, test/player_sheet_collapse_test.dart
- Pattern-Key: flutter.shared_artwork_safe_area
