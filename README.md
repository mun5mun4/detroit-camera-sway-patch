# Detroit: Become Human — Camera Sway Patch

A reversible Windows patch that suppresses procedural camera position and rotation noise in one supported Steam executable. It targets the subtle, continuous camera sway that can make the view feel unsteady.

**It also suppresses intentional impact, explosion, or quake shake that uses the same camera modifiers.** Camera keyframe animations, normal tracking/transitions, focal-angle noise, and depth-of-field effects are unchanged.

This repository contains the patch tool and byte replacements, **not the game or a modified game executable**. You need your own installation.

[Download the latest release](https://github.com/mun5mun4/detroit-camera-sway-patch/releases/latest)

## Install

1. Download the patch ZIP from the [latest release](https://github.com/mun5mun4/detroit-camera-sway-patch/releases/latest), then extract it. Alternatively, use **Code → Download ZIP** on this repository.
2. Close the game. In Steam, use **Manage → Browse local files** to find the folder containing `DetroitBecomeHuman.exe`.
3. Copy these four files into that folder:
   - `Apply-CameraSway.cmd`
   - `Restore-CameraSway.cmd`
   - `Patch-CameraSway.ps1`
   - `camera-sway.manifest.json`
4. Run `Apply-CameraSway.cmd`. Wait for `Patch applied and SHA-256 verified.`
5. Launch the game normally through Steam.

The tool creates `DetroitBecomeHuman.exe.camera-sway.original.bak` beside the executable. Keep this backup. It does not start or stop the game, and it refuses to replace a running game's executable.

## Restore

Close the game and run `Restore-CameraSway.cmd`. Successful restoration prints `Original game file restored and SHA-256 verified.` The backup is retained. If the executable is already original, the tool reports that nothing needs changing.

## Compatibility

- Windows PowerShell 5.1 or later; the included launchers use Windows PowerShell.
- Analyzed Steam build: **12158144**.
- Executable size: **57,986,328 bytes**.
- The **complete SHA-256 hash**, not the build label alone, determines support. Other versions and other executable modifications are refused.

| File state | SHA-256 |
| --- | --- |
| Original | `ecf52321921387e683904e089082d76b973326fc093af14e524056715519c1cf` |
| Patched | `698f492fde7b26e614c488c129609674fb00de05a7622192ef862eb5fcd3809b` |

Steam updates or file verification may remove the patch. Do not change the manifest's hashes to force another version to match.

## Validation and limits

The original patch was developed with offline x86-64 disassembly and independent review of both camera-noise paths. It changes 15 actual bytes across seven ranges while retaining state updates and existing function cleanup. The initial player reported that the movement causing discomfort appeared to be gone after applying it; this is one report, not a full-game compatibility or stability test.

The tool's synthetic tests exercise backup/restore, exact output hashes, invalid input rejection, running-process refusal, and replacement failure. They do not execute game code. [Technical notes](docs/technical-notes.md) describe the patch sites and scope.

## Advanced use

If you keep the patch files outside the game folder, supply the executable path:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Patch-CameraSway.ps1 -Mode Apply -GamePath "C:\Games\Detroit Become Human\DetroitBecomeHuman.exe"
```

Modes: `Status` (default), `Apply`, `Restore`, and `Build`. `Build` produces a separate patched copy using `-OutputPath` and refuses to overwrite an existing output. The standard installation uses `Apply`; do not launch a standalone `Build` output from the patch folder.

Run the synthetic test suite on Windows:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Test-PatchCameraSway.ps1
```

---

## 한국어 사용법

게임 화면이 미세하게 계속 흔들리는 현상을 줄이기 위한 복구 가능한 패치입니다. 지원되는 Steam 실행 파일에서 자동 카메라 위치·회전 노이즈를 억제합니다.

**같은 코드를 사용하는 충격·폭발·지진 연출의 흔들림도 억제될 수 있습니다.** 카메라 키프레임, 기본 추적·전환, 화각 노이즈와 피사계 심도 효과는 변경하지 않습니다. 게임 실행 파일은 배포하지 않습니다.

### 적용

1. [최신 릴리스](https://github.com/mun5mun4/detroit-camera-sway-patch/releases/latest)에서 패치 ZIP을 내려받고 압축을 풉니다. 저장소의 **Code → Download ZIP**도 사용할 수 있습니다.
2. 게임을 완전히 종료합니다. Steam의 **관리 → 로컬 파일 탐색**으로 `DetroitBecomeHuman.exe`가 있는 폴더를 엽니다.
3. `Apply-CameraSway.cmd`, `Restore-CameraSway.cmd`, `Patch-CameraSway.ps1`, `camera-sway.manifest.json` 네 파일을 해당 게임 폴더에 복사합니다.
4. `Apply-CameraSway.cmd`를 실행하고 `Patch applied and SHA-256 verified.` 메시지를 확인합니다.
5. 평소처럼 Steam에서 게임을 실행합니다.

자동 생성되는 `DetroitBecomeHuman.exe.camera-sway.original.bak` 파일은 원본 백업이므로 보관하세요. 도구는 게임을 실행하거나 강제 종료하지 않습니다.

### 복구와 지원 범위

게임 종료 후 `Restore-CameraSway.cmd`를 실행하면 원본으로 복구됩니다. 지원 파일은 위 표의 SHA-256과 정확히 일치해야 하며, 다른 버전이나 다른 실행 파일 수정이 적용된 경우 거부합니다. Steam 업데이트나 파일 무결성 검사로 패치가 해제될 수 있습니다.

최초 사용자는 적용 후 멀미를 유발하던 움직임이 사라진 것 같다고 보고했습니다. 전체 게임 구간의 효과·안정성을 보장하는 검증은 아닙니다. 자동 테스트는 패치 도구의 동작을 합성 파일로 확인하며 게임을 실행하지 않습니다.
