# 기술 아키텍처 — Godot 4.8

## 엔진 및 빌드 결정
- Godot 4.8 Stable, GDScript 중심.
- Windows x86_64가 1차 배포 플랫폼.
- GitHub Actions의 GitHub-hosted windows-latest에서 공식 Godot Windows 바이너리와 export templates를 내려받아 사용한다.
- CI에서는 --headless --editor --import 후 Windows Desktop preset으로 내보낸다.
- 기본 렌더러는 GL Compatibility. 고급 렌더링은 목표 GPU에서 확인한 뒤 선택적으로 도입한다.

## 런타임 모듈 경계
- Character: CharacterBody3D 기반 플레이어, 입력, 이동, 상태
- Camera: Node3D 피벗 + SpringArm3D + Camera3D
- Animation: AnimationTree, AnimationPlayer, Skeleton3D 포즈 및 Morph 제어
- Combat: 공격 판정, 피격, 피해, 쿨다운
- World: 테스트 맵, 상호작용 지점, 구역 스트리밍
- AI: 적 캐릭터 상태 및 NavigationAgent3D
- UI: HUD, 메뉴, 설정
- Save: ConfigFile 및 사용자 진행 데이터

## MMD 에셋 파이프라인
원본 PMX/PMD + 텍스처 → Blender/MMD Tools 검수 → PMX sidecar 추출 → GLB 생성 → Godot glTF 임포트 → Skeleton3D / MeshInstance3D / StandardMaterial3D 또는 ShaderMaterial → 런타임 검수.

Godot의 glTF 2.0 파이프라인을 표준 교환 경로로 사용한다. GLB의 스킨/본 계층은 Godot의 Skeleton3D로 가져오며, MMD 전용 데이터는 sidecar와 별도 런타임 어댑터로 유지한다. 변환기가 보존하지 못한 MMD 기능이 자동으로 복원된다고 가정하지 않는다.

## MMD 데이터 매핑
- BDEF1/BDEF2/BDEF4: glTF JOINTS_0 / WEIGHTS_0로 매핑.
- SDEF/QDEF: glTF 표준 스키닝과 일치하지 않으므로 명시적 LBS 근사 여부를 선택하고 원본 sidecar는 보존.
- Bone Morph: PMX 본 인덱스/이름/translation/quaternion을 보존하고 Godot Skeleton3D 로컬 포즈 어댑터로 연결.
- Vertex Morph: glTF morph target으로 실제 생성된 경우에만 Godot Mesh의 blend shape 경로로 연결. 현재 변환기는 자동 생성하지 않음.
- Material Morph: Godot ShaderMaterial 파라미터 또는 재질별 가시성/값으로 재구성.
- IK / 강체 / 조인트 / 물리 impulse: PMX 원본 메타데이터 보존 후 Godot SkeletonIK3D, PhysicalBoneSimulator3D, Generic6DOFJoint3D 등으로 별도 재구성. 자동 변환으로 간주하지 않음.

## 성능 방향
- Windows 64-bit, 1080p 기준 플레이어블 수직 슬라이스부터 구축.
- 초기에는 GL Compatibility, 제한된 실시간 그림자, 간결한 충돌 형상 사용.
- 애니메이션, 스키닝, 드로우콜, 텍스처 메모리와 물리 비용을 분리 측정한 뒤 품질 옵션을 설계.

## 품질 게이트
1. 메시/텍스처 누락 없음
2. 스켈레톤 방향과 스케일 정상
3. 관절 변형 및 웨이트 정상
4. 얼굴 모프/눈/입 검증
5. 애니메이션 루프 및 발 미끄러짐 검증
6. 헤어/의상 물리 안정성 검증
7. 게임 내 조명에서 재질 확인
8. Windows 패키징 및 실행 검증

## 저장소 정책
- GDScript, 씬, 리소스 설정, 변환 도구 및 문서는 Git으로 관리.
- 원본/대용량 에셋은 라이선스 확인 후 Git LFS 또는 비공개 저장 경로 검토.
- GitHub Actions는 Windows 호스트 러너를 사용하며 self-hosted runner를 요구하지 않는다.
- Plugins/MMDGMorphRuntime 및 tools/ue5는 레거시 Unreal 참고 자료이며 활성 게임 빌드에서 사용하지 않는다.
