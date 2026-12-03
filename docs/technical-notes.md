# Technical notes

These notes summarize the offline analysis performed on 2026-10-23. All addresses are preferred-base virtual addresses for an x86-64 PE image based at `0x140000000`; manifest offsets are raw **file offsets**. Only the exact original hash listed in the README is supported.

## Single-axis noise

`CAMERA_MODIFIER_NOISE` is linked through registration at `0x1409E6EF0` (type `0xFF4`), constructor `0x1409E64E0`, and vtable `0x141E53D88` slot `+0x248` to the apply routine at `0x1409E6670`.

The routine updates noise/state, then dispatches through a 14-entry table at `0x1409E686C`. Modes 2–4 add position noise on X/Y/Z; modes 5–7 add rotation noise. Their table entries are redirected to existing common cleanup at `0x1409E684A`, retaining state updates and the original register/stack epilogue.

| File offset | Original bytes | Patched bytes | Mode |
| --- | --- | --- | --- |
| `0x9E5E70` | `29 67 9E 00` | `4A 68 9E 00` | Position X |
| `0x9E5E74` | `74 67 9E 00` | `4A 68 9E 00` | Position Y |
| `0x9E5E78` | `93 67 9E 00` | `4A 68 9E 00` | Position Z |
| `0x9E5E7C` | `B2 67 9E 00` | `4A 68 9E 00` | Rotation X |
| `0x9E5E80` | `D2 67 9E 00` | `4A 68 9E 00` | Rotation Y |
| `0x9E5E84` | `F2 67 9E 00` | `4A 68 9E 00` | Rotation Z |

The entries remain little-endian RVAs, preserving the existing ASLR-aware dispatch. Mode 1 (focal angle), modes 8–14 (DOF-related or existing no-op cases), and the out-of-range path are unchanged.

## Multi-axis noise

`CAMERA_MODIFIER_MULTI_NOISE` is linked through registration `0x1409E5D00` (type `0xFD6`), constructor `0x1409E47A0`, and vtable `0x141E53B38` slot `+0x248` to apply routine `0x1409E4D50`.

After amplitude/state helper `0x1409E4FE0`, a common scalar in XMM9 multiplies six independent noise values. At file offset `0x9E4390` / preferred VA `0x1409E4D90`, the patch changes one four-byte instruction:

```asm
; Original: 44 0F 28 C8
movaps xmm9, xmm0
; Patched: 45 0F 57 C9
xorps xmm9, xmm9
```

For normal finite values, all six contributions become zero. The phase writes, amplitude/state call, other instruction boundaries, branches, register saves/restores, and final matrix path remain intact.

`MOVIE_CAMERA_QUAKE_FX_ACTION` creates modifier type `0xFD6` and configures it through `0x1409E5310`. Consequently this patch also suppresses intentional quake/impact shake using that implementation; it does not isolate idle sway from those effects.

## Verification and limits

- PE parsing and Capstone disassembly followed class registration, constructors, vtables, and data flow. Both changes were independently cross-reviewed.
- All 14 dispatch entries were compared; only position/rotation entries change.
- The new instruction is the same length. No function sizes or stack layout change.
- None of the 248,473 examined nonpadding relocation entries overlaps a patched range.
- Seven four-byte replacement ranges cover 28 bytes, of which **15 actually differ**. Full original and patched file hashes were verified offline.
- The patcher validates hashes and original bytes, preserves a verified backup, and uses same-directory staged replacement. Unknown executables or backups are refused.
- The Windows synthetic test suite checks patch-tool behavior without executing game code. The initial suite passed 23 cases; the public distribution adds a regression check for the portable default game path.
- One player reported apparent improvement after applying the original patch. No scene-level runtime tracing or comprehensive gameplay stability test was performed.
- Camera keyframes, base tracking/transitions, focal-angle noise, and depth-of-field effects are outside the patch.

No decompiled source is claimed. The analysis used successful disassembly after the decompiler provider timed out during initial analysis.
