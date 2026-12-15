# MMD 캐릭터 통합 파이프라인

## 목적
사용자가 제공한 PMX/PMD 모델을 Unreal Engine에서 사용할 수 있는 캐릭터 에셋으로 변환하고, 원본 외형과 표정/애니메이션 특징을 가능한 범위에서 보존한다.

## 현재 분석된 입력
2026-12-15 업로드된 `Miharu Hirano - Beach Fun Bikini` 모델의 PMX 구조 분석 결과는 [MMD 모델 분석 보고서](MMD_MODEL_ANALYSIS.md)에 기록했다.

핵심 특성:
- PMX 2.0, 정점 42,815, 삼각형 62,373
- 본 422, IK 본 4
- Bone Morph 33, Material Morph 3, Vertex Morph 0
- 강체 67, 조인트 63
- 재질 49, 참조 텍스처 33, 추가 UV 3채널

원본 모델/텍스처는 저장소에 넣지 않고 사용자 제공 원본으로만 분석한다.

## 구현된 분석 도구

저장소의 `tools/pmx_inspect.py`는 PMX 바이너리를 읽기 전용으로 검사해 구조 요약 JSON을 출력한다. 예:

```powershell
py -3 tools/pmx_inspect.py "path\\to\\model.pmx" --output model-analysis.json
```

현재 도구는 PMX 구조 검사기이며 FBX/GLB 생성기나 Unreal 에셋 임포터가 아니다. 변환기를 구현하기 전 원본 PMX의 정점·인덱스·본·Morph·물리 데이터를 독립적으로 검증하는 단계다. 단위 테스트는 `tests/test_pmx_inspect.py`에 있으며 Windows Actions에서 실행하도록 연결했다.

## 필요한 입력
- PMX 또는 PMD 파일
- 모델이 참조하는 모든 텍스처
- 라이선스/이용 약관 또는 배포 페이지
- 선택 사항: VMD 모션, 카메라 모션, 물리 설정 정보
- 선택 사항: 모델 제작자가 제공한 변환 지침

텍스처 경로가 상대 경로인 경우 원본 폴더 구조를 유지한다. 경로 대소문자 차이로 인한 누락을 방지하기 위해 대소문자 무시 탐색 후 실제 파일명으로 경로를 정규화한다. 누락된 텍스처가 있으면 임의 대체하지 않고 보고한다.

## 도구
- Blender
- Blender MMD Tools 애드온
- Unreal Engine FBX 파이프라인
- 필요 시 보조 스크립트 및 메시/텍스처 검사 도구

도구 버전은 실제 환경에서 호환성을 확인한 뒤 기록한다.

## 변환 절차
1. 원본 파일을 읽기 전용으로 보관하고 SHA-256 체크섬을 기록한다.
2. Blender에서 모델을 가져와 텍스처, 본, Morph, 강체, 관절을 검사한다.
3. 본 이름/계층/축/스케일 및 좌표계를 확인한다.
4. 본 계층을 보존한 커스텀 스켈레톤을 우선 생성하고, 게임용 공통 스켈레톤 리타깃은 별도 단계로 둔다.
5. BDEF1/BDEF2/BDEF4 웨이트를 변환하고 관절 변형을 포즈 테스트로 검증한다.
6. 재질을 PBR 기반으로 재구성한다. 원본 toon/Raycast Effects 셰이딩은 별도 룩 개발로 보완한다.
7. Bone Morph는 Unreal Morph Target으로 단순 치환하지 않는다. 포즈 에셋, 애니메이션 커브 또는 Control Rig 기반으로 재구성한다. 실제 Vertex Morph가 존재하는 모델만 정점 기반 Morph Target으로 변환한다.
8. Material Morph는 머티리얼 파라미터/컴포넌트 가시성으로 매핑하고 검증한다.
9. 걷기/달리기/점프 등 게임용 모션을 확보하거나 리타깃한다.
10. 머리카락/의상/가방 등 보조 물리는 부위별로 분리해 Chaos 기반 설정을 제작한다. PMX 질량/단위 및 충돌 마스크를 검증하기 전 원본 값을 그대로 사용하지 않는다.
11. Unreal 테스트 맵에서 조명, 애니메이션, 표정, 충돌, 물리 안정성 및 성능을 확인한다.

## 중요한 제한
- PMX의 모든 재질/Morph/물리/IK 기능이 FBX로 자동 보존되는 것은 아니다.
- Bone Morph와 Vertex Morph는 서로 다른 데이터이므로 변환 경로를 구분한다.
- MMD 물리와 Unreal Chaos는 동작 방식이 다르므로 재구성이 필요하다.
- VMD 모션은 본 구조와 이름이 다르면 리타깃 및 보정이 필요하다.
- 반실사 재질은 원본 텍스처만으로 완성되지 않을 수 있으며, 추가 셰이더/텍스처 작업이 필요하다.

## 검수 체크리스트
- [x] 업로드 PMX 바이너리 구조 파싱
- [x] PMX 참조 텍스처 경로와 ZIP 파일 대조
- [ ] 기준 모델(주 모델/Original Mesh) 선택 및 뷰포트 비교
- [ ] 라이선스 및 개인 사용 범위 확인
- [ ] 모델 임포트 성공
- [ ] 메시/텍스처 누락 없음
- [ ] 스켈레톤 및 웨이트 검수
- [ ] 표정 Bone Morph 검수
- [ ] Material Morph 검수
- [ ] 헤어/의상 물리 검수
- [ ] 이동 애니메이션 검수
- [ ] 전투 애니메이션 검수
- [ ] Unreal 내 시각 품질 승인
- [ ] Windows 빌드에서 런타임 검증

## 1차 메시 내보내기 도구 (구현됨)

`tools/pmx_mesh_export.py`는 PMX에서 정적 메시 데이터를 OBJ로 내보내고, 스키닝 정보를 별도 JSON으로 보존한다.

```powershell
py -3 tools/pmx_mesh_export.py "path\\to\\model.pmx"
# 기본 출력: model.obj 및 model.skin.json
```

출력 구성:
- OBJ: 정점 위치, UV0, 노멀, 재질별 face group
- JSON sidecar: 원본 정점/노멀/UV, 추가 UV 채널, BDEF1/BDEF2/BDEF4 본 인덱스와 웨이트, 재질별 인덱스 범위, 텍스처 참조
- 원본 좌표계와 스케일은 추측 변환하지 않고 그대로 보존한다.

현재 범위와 주의사항:
- SDEF/QDEF 정점은 근사 변환하지 않고 명시적으로 중단한다.
- 본 이름/계층/PMX 위치/플래그와 IK 링크, Morph 레코드, 표시 프레임, 강체 및 조인트 원본 파라미터를 sidecar에 기록한다. 본 위치로부터 parent-relative translation과 translation-only inverse bind matrix 후보도 계산한다. 축/단위 변환 및 Unreal/Chaos용 에셋 변환은 아직 수행하지 않는다.
- OBJ 자체에는 스키닝이 없으며 스키닝 데이터는 sidecar에만 있다. 따라서 이 결과물을 Unreal Skeletal Mesh라고 부르거나 바로 게임 캐릭터로 사용할 수 있다고 간주하면 안 된다.
- Bind pose 계산은 PMX 본의 model-space 위치를 이용하며 bind orientation을 identity로 가정한다. 따라서 inverse bind matrix는 translation-only 후보이며, 원본 모델 포즈와 대조하기 전 최종 스켈레탈 데이터로 간주하면 안 된다.\n- Morph 파서는 Group/Flip, Vertex, Bone, UV 계열, Material, Impulse 타입의 항목을 PMX 원본 참조와 값으로 보존한다. Bone Morph의 회전은 원본 quaternion 성분 순서로 기록하며 Unreal 애니메이션 커브나 Morph Target으로 자동 변환하지 않는다.
- 표시 프레임의 본/Morph 참조도 보존한다.
- 물리 파서는 강체의 형상/크기/위치/회전/질량/감쇠/반발/마찰/모드와 조인트의 연결/제한/스프링 파라미터를 보존한다. Chaos Body/Constraint 생성은 별도 변환 단계다. PMX 2.1 soft-body 데이터는 현재 디코딩하지 않고 trailing byte 수로 남긴다.
- 다음 구현 단계는 identity bind orientation 가정의 유효성을 원본 모델에서 확인하고, 명시적인 좌표계/단위 변환 정책과 glTF 스켈레탈 메시 생성을 구현하는 것이다.



## GLB 스켈레탈 메시 생성기 (초기 구현)

두 단계로 실행한다.

```powershell
py -3 tools/pmx_mesh_export.py "path\\to\\model.pmx"
py -3 tools/sidecar_to_glb.py "path\\to\\model.skin.json" --output "path\\to\\model.glb" --approximate-deform
```

GLB 출력 범위:
- PMX 정점/노멀/UV와 원본 face index를 사용한 재질별 primitive
- BDEF1/BDEF2/BDEF4 웨이트를 glTF JOINTS_0 / WEIGHTS_0로 변환\n- SDEF의 C/R0/R1 보정값과 QDEF 웨이트를 PMX sidecar에 보존\n- `--approximate-deform` 옵션을 명시한 경우 SDEF/QDEF 영향 본을 glTF linear-blend skinning으로 근사 변환\n- Bone Morph, Material Morph, 표시 프레임, 강체 및 조인트 데이터를 GLB `extras`에 원본 PMX 메타데이터로 보존
- 본 노드 계층, 상대 이동, inverse bind matrix 후보로 glTF skin 구성
- glTF 기본 PBR 재질 슬롯 생성

중요한 제약:
- sidecar의 bind pose는 본 회전을 identity로 간주한 translation-only 근사다. 이 GLB는 파이프라인 초기 산출물이며 원본 MMD 포즈와 일치한다고 보증하지 않는다.
- SDEF의 비선형 보정과 QDEF의 quaternion blend는 glTF 표준 스키닝으로 표현되지 않는다. `--approximate-deform`을 명시하지 않으면 GLB 생성을 거부하며, 옵션을 사용해도 결과는 linear-blend 근사다. 정확한 MMD 변형과 동일하지 않다.
- MMD Bone Morph / Material Morph, IK 평가, PMX 강체·조인트는 GLB `extras` 메타데이터에 보존될 뿐 glTF 애니메이션/Chaos로 변환되지 않는다.
- PMX 2.1 soft-body 데이터가 미해석 trailing bytes로 남으면 GLB 생성을 중단한다.
- 텍스처 이미지 자체는 GLB에 임베드하지 않으며, MMD toon/Raycast 셰이딩도 변환하지 않는다.
- 좌표축과 단위는 자동 변환하지 않는다. Unreal에 임포트하기 전 Blender 또는 별도 변환 단계에서 축/스케일 정책을 명시해야 한다.
- 따라서 생성 GLB는 즉시 게임에 투입 가능한 승인 에셋이 아니라, 스켈레탈 메시 변환을 검증하기 위한 중간 산출물이다.


## SDEF/QDEF 및 Morph 런타임 데이터

PMX 메시 추출기는 SDEF의 두 본 인덱스/가중치와 C/R0/R1 보정 벡터를 보존하고, QDEF의 네 본 인덱스/가중치를 보존한다. glTF 표준 스키닝은 이 변형 방식을 직접 표현하지 못하므로 다음 옵션은 명시적인 LBS 근사만 허용한다.

```powershell
py -3 tools/sidecar_to_glb.py "path\\to\\model.skin.json" --approximate-deform
```

근사 옵션을 생략하면 SDEF/QDEF 정점이 포함된 sidecar의 GLB 생성을 중단한다. 근사 결과를 원본 MMD와 동일한 변형으로 간주하지 않는다.

Bone Morph와 Material Morph 등 엔진별 런타임 처리를 위한 정규화 manifest는 다음과 같이 생성한다.

```powershell
py -3 tools/pmx_morph_manifest.py "path\\to\\model.skin.json" --output "path\\to\\model.morph.json"
```

manifest는 본별 translation/quaternion, 재질별 파라미터, 그룹/플립 연결, 정점/UV 오프셋, 물리 impulse 항목을 구분해 기록한다. 그룹 Morph 순환 참조는 manifest 생성 단계에서 거부한다. 이 파일은 Unreal Control Rig/애니메이션 및 머티리얼 런타임 통합을 위한 중간 데이터이며, 그 자체가 실행 가능한 애니메이션 에셋은 아니다.


## PMX Morph 런타임 명령 평가기 (초기 구현)

엔진에 연결하기 전 Morph 입력값을 본/재질 명령으로 펼치는 참조 평가기를 추가했다.

```powershell
py -3 tools/pmx_morph_manifest.py "path\\to\\model.skin.json"
py -3 tools/pmx_morph_runtime.py "path\\to\\model.morph.json" --weights "{\"2\":1.0,\"5\":0.25}" --output "runtime-commands.json"
```

- Group Morph 연결을 재귀적으로 펼치고, 직접 입력과 여러 그룹 경로의 기여를 누적한다.
- Bone Morph의 translation을 가중 합산하고 quaternion 회전 오프셋을 identity 기준으로 보간해 순서대로 누적한다.
- Material Morph의 PMX multiply/add operation을 구분하고, material index `-1`은 모든 재질에 적용한다.
- manifest에 재질 개수를 기록해 전체 재질 대상 명령을 생성할 수 있게 했다.

현재 제한:
- Flip Morph 선택, Vertex/UV Morph의 실제 버퍼 갱신, 물리 impulse 발행은 아직 구현하지 않았다. 활성 Flip Morph는 잘못된 결과를 내지 않도록 명시적으로 거부한다.
- Bone quaternion 누적은 엔진 중립 참조 정책이며 MMD 원본 런타임과 동일하다고 단정하지 않는다.
- Material 명령은 곱셈 항등원 기준의 상대 파라미터다. Unreal 어댑터는 원본 재질 기준값과 결합해야 한다.
- 이 도구는 Unreal Editor/게임 런타임에서 실행되는 플러그인이 아니라 중간 JSON 명령 생성기다.


## Unreal Engine 런타임 플러그인 (초기 연결 계층)

`Plugins/MMDGMorphRuntime`에 Unreal Runtime 플러그인 골격과 `UPMXMorphCommandComponent`를 추가했다.

1. 저장소의 `Plugins/MMDGMorphRuntime/MMDGMorphRuntime.uplugin`을 Unreal 프로젝트의 `Plugins` 아래에 둔다.
2. 프로젝트를 C++ 프로젝트로 생성/갱신하고 에디터에서 플러그인을 활성화한다.
3. PMX sidecar → morph manifest → runtime command JSON 순서로 생성한다.
4. 캐릭터 Actor에 `PMXMorphCommandComponent`를 추가하고 대상 SkeletalMeshComponent를 지정한다.
5. `LoadCommandsFromFile`로 JSON을 읽고, 애니메이션 포즈 평가가 끝난 시점에 `ApplyCommands`를 호출한다.
6. 본 기준 포즈를 바꾸면 `ClearCachedBoneBases`를 호출해 캐시를 비운다.

런타임 JSON은 Morph manifest의 본 인덱스-이름 표를 함께 포함한다. 본 이름은 Unreal Skeleton의 본 이름과 일치해야 한다. Material Instance에는 다음 파라미터 이름을 선언해야 한다.

- Vector: `MMD_Diffuse`, `MMD_Specular`, `MMD_Ambient`, `MMD_EdgeColor`, `MMD_TextureTint`, `MMD_SphereTint`, `MMD_ToonTint`
- Scalar: `MMD_SpecularPower`, `MMD_EdgeSize`

중요한 통합 조건과 제한:
- `SourceToUnrealTransform`은 PMX 원본 좌표/단위를 Unreal 좌표/센티미터로 매핑하는 명시적 변환이다. 기본값은 Identity이며, 실제 모델의 축/단위를 검증해 설정하기 전에는 기본값으로 본 Morph를 적용하지 않는다.
- 본 변환은 현재 컴포넌트 공간의 캡처 기준 포즈에 오프셋을 더한다. 애니메이션 평가 이후 호출해야 하며, 기준 포즈/애니메이션이 바뀌면 캐시를 초기화해야 한다. 이것은 아직 AnimGraph 노드나 Control Rig 통합이 아니다.
- 이 플러그인은 Bone/Material Morph 명령의 초기 적용 계층이다. Vertex Morph는 동일한 이름으로 사전 임포트된 Unreal Morph Target에 가중치를 전달한다. PMX 정점 오프셋으로부터 Unreal Morph Target 지오메트리를 자동 생성하지는 않는다. UV Morph, Flip Morph, 물리 impulse, PMX IK, Chaos 강체/Constraint 생성은 지원하지 않는다.
- Material 파라미터는 대상 머티리얼에서 위 이름으로 직접 구현해야 한다. toon/Raycast 셰이더를 자동 재현하지 않는다.
- 현재 저장소에는 Unreal `.uproject`가 없으므로 이 플러그인은 프로젝트에 연결/컴파일되지 않았다. 실제 UE 버전에서 API 호환성, 본 공간, 좌표 변환, 시각 결과를 검증해야 한다.


### Vertex Morph 적용 경로 추가

런타임 평가기는 활성 PMX Vertex Morph의 가중치를 `vertex_morph_commands`에 원본 Morph 이름으로 기록한다. `UPMXMorphCommandComponent`는 대상 Skeletal Mesh에 같은 이름의 Morph Target이 존재하면 `SetMorphTarget`으로 가중치를 적용하고, 다음 명령에서 사라진 이전 Morph Target은 0으로 초기화한다. 따라서 실제 적용을 위해서는 PMX Vertex Morph 정점 오프셋으로 생성된 Morph Target 지오메트리가 먼저 Skeletal Mesh에 임포트되어 있어야 한다. 현재 제공 모델은 분석상 Vertex Morph가 0개이고 Bone Morph가 33개이므로 이 경로만으로 표정 전체가 재현되지는 않는다.

### 가장 빠른 Unreal Editor 연결 절차

1. Unreal Editor에서 C++ 기반의 빈 Games 프로젝트를 생성한다(설치된 UE5 버전을 사용).
2. 저장소의 `Plugins/MMDGMorphRuntime` 폴더를 프로젝트 루트의 `Plugins/MMDGMorphRuntime`로 복사한다.
3. 프로젝트를 닫고 `.uproject`를 우클릭해 IDE 프로젝트 파일을 생성한 뒤, 프로젝트 타깃을 빌드한다. 이 단계가 실제 플러그인 컴파일이다.
4. 프로젝트를 열어 Plugins 창에서 **MMDG Morph Runtime**을 활성화하고 재시작한다.
5. PMX에서 변환한 Skeletal Mesh를 임포트하고 캐릭터 Actor에 `PMXMorphCommandComponent`를 추가한다. `TargetMesh`에 실제 SkeletalMeshComponent를 지정한다.
6. `SourceToUnrealTransform`을 모델 축/단위에 맞게 설정하고, 런타임 JSON을 `LoadCommandsFromFile`로 읽은 뒤 애니메이션 포즈 평가 후 `ApplyCommands`를 호출한다.

현재 저장소에는 `.uproject`와 실제 Skeletal Mesh 에셋이 없으므로 이 절차를 대신 실행하거나 컴파일 성공을 확인할 수는 없다. `SetMorphTarget`은 Unreal의 공식 SkeletalMeshComponent API이며 대상 에셋에 이름이 일치하는 Morph Target이 있어야 동작한다.
