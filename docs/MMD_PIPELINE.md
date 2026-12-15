# MMD 캐릭터 통합 파이프라인 — Godot

## 목적
사용자가 제공한 PMX/PMD 모델을 Godot에서 사용할 수 있는 GLB 기반 캐릭터로 변환하고, 본/표정/재질/애니메이션의 원본 특징을 가능한 범위에서 보존한다.

## 현재 분석된 입력
2026-12-15 업로드된 Miharu Hirano - Beach Fun Bikini 모델의 PMX 구조 분석은 MMD_MODEL_ANALYSIS.md에 기록했다.
- PMX 2.0, 정점 42,815, 삼각형 62,373
- 본 422, IK 본 4
- Bone Morph 33, Material Morph 3, Vertex Morph 0
- 강체 67, 조인트 63
- 재질 49, 참조 텍스처 33, 추가 UV 3채널

원본 모델/텍스처는 공개 저장소에 포함하지 않는다.

## 분석 및 변환 도구
- tools/pmx_inspect.py: PMX 바이너리 구조 읽기 전용 검사
- tools/pmx_mesh_export.py: 메시/스키닝/본/Morph/물리 sidecar 추출. PMX 재질의 diffuse/specular/specular power/ambient/draw flags/edge 값과 텍스처 참조를 sidecar에 보존
- scripts/PMXMaterialFactory.gd: sidecar 재질 테이블과 텍스처 파일을 읽어 PMX 인덱스 순서의 Godot StandardMaterial3D 배열 생성
- scripts/PMXMaterialMorphDriver.gd: 생성된 재질을 MeshInstance3D surface에 연결하고 Material Morph 명령 적용 (multiply/add 순서를 affine scale/offset으로 보존)
- scripts/PMXBoneMorphDriver.gd: SkeletonModifier3D로 AnimationMixer 이후 Bone Morph를 적용
- scripts/PMXMorphRuntime.gd: Bone/Material Morph 명령 파일을 각 런타임 어댑터에 전달
- scripts/PMXIKDriver.gd: SkeletonModifier3D로 PMX IK 체인을 AnimationMixer 이후 CCD 보정
- scripts/PMXPhysicsDriver.gd: PMX 강체/6자유도 조인트 변환, 본 고정 강체 동기화 및 mode 2 물리→본 전달 구성
- scripts/PMXPhysicsBoneModifier.gd: PMX mode 2 RigidBody3D 결과를 Skeleton3D 본 포즈로 전달
- tools/sidecar_to_glb.py: GLB 스켈레탈 메시 생성
- tools/pmx_morph_manifest.py: 엔진 중립 Morph manifest 생성
- tools/pmx_morph_runtime.py: Group/Bone/Material Morph 명령 평가

예시:
~~~powershell
py -3 tools/pmx_inspect.py "path\to\model.pmx" --output model-analysis.json
py -3 tools/pmx_mesh_export.py "path\to\model.pmx"
py -3 tools/sidecar_to_glb.py "path\to\model.skin.json" --output "characters\player.glb" --approximate-deform
py -3 tools/pmx_morph_manifest.py "path\to\model.skin.json" --output "model.morph.json"
py -3 tools/pmx_morph_runtime.py "model.morph.json" --weights "{\"2\":1.0}" --output "runtime-commands.json"
~~~

## Godot 통합 절차
1. 원본 파일을 읽기 전용으로 보관하고 SHA-256 체크섬을 기록한다.
2. Blender/MMD Tools에서 메시, 텍스처, 본, 웨이트, Morph, 물리를 확인한다.
3. PMX sidecar를 생성하고 원본 축/단위/본 계층을 확인한다.
4. GLB를 생성해 Godot 프로젝트의 res://characters/player.glb에 둔다.
5. Godot가 GLB를 glTF 리소스로 임포트하도록 한다. 플레이어 씬은 해당 경로에 GLB가 존재하면 자동 인스턴스하고, 없으면 테스트용 캡슐을 표시한다.
6. 플레이어는 GLB 하위 Skeleton3D를 자동 탐색하고 `PMXBoneMorphDriver.configure_from_sidecar()`로 PMX 본 인덱스를 Skeleton3D 본 이름에 매핑한다. 일본어 본 이름을 우선하고 영어 이름을 대체 키로 사용한다.
7. `PlayerController.pmx_morph_commands`에 `pmx_morph_runtime.py`가 생성한 명령 JSON을 지정하면 `PMXMorphRuntime`이 Bone/Material Morph 드라이버에 함께 전달한다. Bone Morph와 IK는 Skeleton3D 자식 SkeletonModifier3D로 등록되어 AnimationMixer 평가 뒤에 실행된다. Bone Morph는 현재 애니메이션 포즈에 오프셋을 합산한다. 좌표 변환과 실제 변형은 모델별 시각 검증이 필요하다.
8. `PMXIKDriver`는 sidecar의 IK controller/effector/link를 Skeleton3D 본에 매핑하고 Bone Morph 적용 뒤 CCD 반복 보정을 수행한다. 링크 제한은 Euler 각도 클램프 근사이므로 MMD 원본과 동일하다고 간주하지 않는다.
9. 플레이어는 sidecar의 강체를 `PMXPhysicsDriver`로 Godot CollisionShape3D 및 AnimatableBody3D/RigidBody3D에 초기 변환한다. PMX mode 0 본 고정 강체는 Skeleton3D 본 포즈에 따라 움직이도록 동기화한다. PMX 6자유도 Joint는 Generic6DOFJoint3D의 선형/각도 제한과 스프링 강성으로 근사한다. PMX mode 2의 RigidBody3D 결과는 초기 body-to-bone 오프셋을 통해 SkeletonModifier3D에서 본 포즈로 전달한다. 물리 안정성 및 실제 의상/헤어 움직임은 별도 검수가 필요하다. 비정상 질량은 시뮬레이션 폭주 방지를 위해 kinematic body로 강등한다.
10. PMXMaterialMorphDriver의 `load_materials_from_sidecar(sidecar_path, texture_root)`를 호출해 sidecar 기반 재질을 생성한다. Exporter는 빈 PMX 재질 슬롯을 건너뛰는 GLB primitive 순서를 `glb_surface_index`로 기록하며, 드라이버는 이 매핑으로 PMX 재질 인덱스와 실제 Godot mesh surface 인덱스를 연결한다. `texture_root`를 생략하면 sidecar가 있는 디렉터리에서 텍스처를 찾는다. 생성기는 PMX diffuse/specular/specular power/ambient와 diffuse texture를 Godot StandardMaterial3D로 근사하고, 재질 인덱스 순서로 드라이버에 등록한다. 플레이어는 `characters/player.skin.json`이 있으면 GLB 하위 MeshInstance3D를 자동 수집해 재질 드라이버를 구성한다. Python evaluator는 PMX Material Morph의 곱셈/덧셈 순서를 `base * scale + offset`으로 보존한다. GLB surface 수와 sidecar 매핑 수가 다르면 잘못된 재질 연결을 피하기 위해 해당 MeshInstance3D 전체를 건너뛴다. 다른 경로를 쓸 경우 Player Inspector의 `pmx_material_sidecar`와 `pmx_texture_directory`를 지정한다. 경로 대소문자는 보정하지만 파일명/경로가 다른 경우 자동 추측하지 않는다. PMX sphere/toon 텍스처, edge 렌더링, MMD 고유 조명은 아직 변환하지 않는다. StandardMaterial3D는 PMX 조명 모델과 1:1 대응하지 않으므로 정확한 외형에는 전용 ShaderMaterial이 필요하다.
11. Vertex Morph가 있는 모델은 glTF blend shape 생성 경로를 별도 구현하고, 실제 Mesh blend shape로 임포트된 경우에만 가중치를 적용한다.
12. 정확한 관절 프레임/축 검수, 물리 파라미터 튜닝, 헤어/의상 충돌 및 게임 애니메이션 검수는 후속 작업이다.

## GLB 변환기의 한계
- BDEF1/BDEF2/BDEF4 웨이트는 glTF JOINTS_0 / WEIGHTS_0로 변환한다.
- SDEF/QDEF는 glTF 표준 스키닝으로 직접 표현할 수 없다. --approximate-deform은 LBS 근사이며 원본과 동일한 변형이 아니다.
- Bind pose는 본 회전을 identity로 가정한 translation-only 후보이므로 실제 모델과 대조하기 전 최종 스켈레톤으로 승인할 수 없다.
- Bone Morph와 Material Morph는 초기 Godot 런타임 어댑터로 적용할 수 있다. Bone Morph와 IK는 SkeletonModifier3D에서 애니메이션 후처리로 실행된다. 다만 좌표/회전 규약과 실제 모델 변형은 검수 전이며, IK는 CCD 기반 초기 Godot 어댑터가 추가됐고, 강체는 기본 충돌/물리 노드 변환이 추가됐다. IK 제한의 정확성, mode 2 물리 안정성 및 관절 프레임/축 검수는 미완성이다.
- 현재 GLB 생성기는 PMX Vertex Morph를 glTF morph target geometry로 생성하지 않는다.
- diffuse 텍스처는 sidecar의 상대 경로를 이용해 Godot ImageTexture로 로드하는 초기 경로가 추가됐다. sphere/toon 텍스처, edge 렌더링, MMD toon/Raycast 셰이딩은 자동 변환하지 않는다.
- 축/단위는 자동 변환하지 않는다. PMX→Godot 변환 정책을 명시해야 한다.

## Unreal 레거시
Plugins/MMDGMorphRuntime와 tools/ue5는 이전 엔진 실험 코드다. 현재 활성 게임 엔진은 Godot이며 이 Unreal 코드는 새 빌드 및 런타임 경로에서 사용하지 않는다.

## 검수 상태
- [x] PMX 바이너리 구조 파싱
- [x] 메시/본/Morph/물리 sidecar 추출
- [x] GLB 스켈레탈 메시 생성기 초기 구현
- [x] Godot 4.8 프로젝트 및 Windows 호스트 러너 빌드 구성
- [ ] 실제 캐릭터 GLB 임포트 및 화면 검수
- [ ] 본 축/스케일/웨이트 검수
- [x] Bone Morph 명령의 Godot Skeleton3D 초기 어댑터 추가 (좌표/포즈 검수 전)
- [x] Material Morph 명령의 Godot Material/ShaderMaterial 초기 어댑터 추가 (재질 인덱스 연결 및 시각 검수 전)
- [x] PMX 재질 기본 파라미터를 sidecar에 보존하고 Godot mesh surface override 연결 경로 추가
- [x] Sidecar 기반 Godot 재질 생성 및 diffuse 텍스처 경로 로딩 초기 구현
- [x] 빈 PMX 재질 슬롯을 고려한 PMX material ↔ GLB surface 인덱스 매핑
- [x] 플레이어 캐릭터 GLB 연결 시 sidecar 기반 재질 자동 적용
- [x] PMX 본 이름/인덱스와 Godot Skeleton3D 자동 매핑
- [x] 플레이어의 Bone/Material Morph 명령 통합 런타임 연결
- [x] PMX IK 체인 자동 매핑 및 CCD 초기 solver 연결 (관절 제한 검수 전)
- [x] PMX 강체의 기본 Godot 충돌/물리 노드 생성
- [x] PMX 6자유도 Joint의 선형/각도 제한 및 스프링 초기 변환
- [x] PMX mode 0 본 고정 강체의 Skeleton3D 동기화
- [x] PMX mode 2 RigidBody3D 결과의 Skeleton3D 본 포즈 전달 (실제 물리 검수 전)
- [ ] Vertex Morph 변환 및 적용
- [ ] 헤어/의상 물리 및 게임 애니메이션 검수
