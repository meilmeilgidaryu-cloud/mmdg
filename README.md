# Modern Fantasy MMD RPG

Windows PC용 현대 판타지 3인칭 3D 액션 RPG 프로젝트입니다.

## 확정된 개발 기반
- 엔진: **Godot 4.8 Stable**
- 언어: GDScript 중심, 필요한 성능 구간만 GDExtension/C++ 검토
- 빌드: GitHub-hosted windows-latest에서 공식 Godot 엔진을 내려받아 Windows x86_64 실행 파일 생성
- 렌더러: GL Compatibility를 기본값으로 사용해 다양한 Windows GPU에서 실행 범위를 넓힘
- 첫 번째 마일스톤: MMD 캐릭터 1종을 연결하고 이동 가능한 Windows 플레이어블 프로토타입 제작

## 현재 구현
- Godot 프로젝트 및 메인 씬 생성
- 3인칭 CharacterBody3D 플레이어
- 전신 절차 애니메이션: 호흡/상체 흔들림, 골반, 목·머리, 어깨·팔꿈치·손목, 다리·무릎·발끝 동작과 보행/달리기/공중 자세
- MMD VMD 바이너리→UTF-8 모션 데이터 변환기 및 본별 키프레임/Bezier 보간 및 vertex/group 표정 모프 재생 런타임 추가
- `characters/source` 아래 VMD가 있으면 Windows 빌드에서 자동 변환하고, `characters/motion/default.json`을 기본 모션으로 재생; VMD가 없으면 전신 절차 애니메이션 사용
- 마우스 자유 시점 카메라, WASD 이동, 달리기, 점프
- 캐릭터 GLB가 characters/player.glb에 있으면 자동으로 연결하고, 없으면 플레이스홀더 캡슐 표시
- PMX Bone Morph와 IK를 Godot SkeletonModifier3D로 구성해 애니메이션 평가 후 적용하는 초기 런타임 추가 (실제 모델 연결·좌표·관절 제한 검수 전)
- PMX Material Morph의 multiply/add 순서를 affine scale/offset으로 보존하고 Godot Material에 적용 (실제 재질 검수 전)
- PMX sidecar에서 재질 기본값과 diffuse 텍스처를 읽어 Godot 재질을 자동 생성하는 `PMXMaterialFactory` 추가, 빈 재질 슬롯을 반영한 PMX↔GLB surface 인덱스 매핑 및 플레이어의 sidecar 자동 재질 적용 추가
- PMX 본 인덱스/일본어·영어 이름을 Godot Skeleton3D에 자동 매핑하고 Bone/Material Morph를 애니메이션 후처리로 재적용
- PMX IK 체인을 CCD 방식으로 자동 연결하고, 강체/충돌 형상/6자유도 조인트를 Godot 물리 노드로 초기 변환
- Bone Morph/IK를 AnimationMixer 이후에 실행하고 mode 0 본 고정 강체를 Skeleton3D 완료 신호에 맞춰 동기화
- PMX mode 0 본 고정 강체의 Skeleton3D 동기화, mode 2 물리→본 포즈 전달 및 비정상 질량 보호 로직 추가
- Windows 호스트 러너용 Godot 4.8 헤드리스 임포트 및 실행 파일 내보내기 workflow

## VMD 모션 추가
`characters/motion/default.vmd`(또는 `characters/source` 아래)에 권한이 확인된 `.vmd` 파일을 넣으면 `tools/vmd_to_json.py`가 본/표정 키프레임을 변환합니다. 기본 재생 파일명은 `default.vmd`이며, 다른 이름은 `PlayerController.gd`의 `vmd_motion_json` 경로를 지정해야 합니다. 현재 런타임은 본 키프레임과 glTF blend shape로 변환된 vertex/group 표정 모프를 재생합니다. 카메라·조명·그림자·IK 스위치 트랙, UV/재질/본/임펄스 모프의 VMD 구동은 아직 지원하지 않습니다.

## GitHub Actions 빌드
.github/workflows/godot-windows-build.yml이 main push / PR에서 Windows x86_64 빌드를 수행하고 MMDG-Windows-x86_64 아티팩트를 업로드합니다. 이 workflow는 빌드/패키징을 수행하며 별도 테스트 스위트는 실행하지 않습니다.

## 문서
- [게임 디자인](docs/GAME_DESIGN.md)
- [Godot 빠른 시작 및 Windows 빌드](docs/GODOT_QUICKSTART.md)
- [Godot 기술 아키텍처](docs/TECHNICAL_ARCHITECTURE.md)
- [MMD 캐릭터 통합 파이프라인](docs/MMD_PIPELINE.md)
- [업로드 모델 구조 분석](docs/MMD_MODEL_ANALYSIS.md)
- [개발 로드맵](docs/ROADMAP.md)

## MMD 에셋 정책
원본 PMX/PMD와 텍스처는 공개 저장소에 포함하지 않습니다. 모델의 게임 내 사용·수정·변환 권한을 확인하고, 허가된 변환 산출물만 별도 에셋 경로로 관리합니다.

## 품질 원칙
원본 MMD 데이터를 보존하고 게임용 변환본을 별도 생성합니다. 본/표정/재질/헤어 및 의상 물리는 항목별로 검수하며, 화면에서 확인하지 않은 모델 통합이나 플레이 품질을 완료했다고 주장하지 않습니다.

## 레거시
Plugins/MMDGMorphRuntime 및 tools/ue5는 이전 Unreal 실험의 참고 코드입니다. 현재 활성 게임 프로젝트와 빌드 경로는 Godot입니다.
