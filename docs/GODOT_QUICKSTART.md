# Godot 4.8 개발 및 Windows 빌드

## 로컬 개발
1. Godot 4.8 Standard Windows x86_64를 공식 사이트에서 내려받는다.
2. 저장소 루트의 project.godot를 Godot Project Manager에서 가져온다.
3. 프로젝트를 열고 F6 또는 F5로 실행한다.
4. 마우스: 시점 회전, WASD: 이동, Shift: 달리기, Space: 점프, Esc: 마우스 해제.

## 캐릭터 연결
허가된 게임용 GLB를 characters/player.glb로 배치한다. 플레이어 씬은 파일이 존재하면 GLB를 자동으로 인스턴스하고 테스트 캡슐을 숨긴다. 모델의 축/스케일/재질/본 계층이 검수되기 전에는 실제 캐릭터 통합 완료로 보지 않는다.

## GitHub-hosted Windows 빌드
.github/workflows/godot-windows-build.yml은 windows-latest에서 공식 Godot 4.8과 export templates를 다운로드한다. 이어서 헤드리스 임포트를 수행하고 Windows Desktop preset으로 build/MMDG.exe를 내보낸 뒤 MMDG-Windows-x86_64 아티팩트를 업로드한다.

이 workflow는 빌드/패키징만 수행하며 별도 테스트 스위트는 실행하지 않는다. 빌드 결과는 Actions의 해당 실행에서 아티팩트로 받는다.

## 수동 Windows 내보내기
Godot Editor의 Project > Export에서 Windows Desktop preset을 사용한다. 공식 export templates가 설치되어 있어야 한다.
