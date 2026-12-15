> **레거시 문서:** 프로젝트 엔진은 Godot 4.8로 전환되었습니다. 이 문서와 tools/ue5 및 Plugins/MMDGMorphRuntime은 이전 Unreal 실험 기록이며 현재 활성 빌드 경로가 아닙니다.

# Unreal Editor 빠른 연결

이 저장소에는 아직 게임 프로젝트(.uproject)나 캐릭터 Skeletal Mesh 에셋이 없다. 아래 스크립트는 사용자가 가진 UE5 프로젝트에 플러그인을 설치하고 활성화하며, Blueprint 전용 프로젝트라면 최소 C++ 게임 모듈/Editor 타깃을 만든 다음 선택적으로 빌드한다.

## 준비
- Unreal Engine 5 설치
- Visual Studio 2022 및 Game development with C++ 워크로드
- UE5에서 생성한 프로젝트의 .uproject 경로
- 설치된 엔진 루트 경로(예: C:\Program Files\Epic Games\UE_5.6)

## 플러그인 설치 + 프로젝트 C++ 타깃 생성

저장소 루트에서 PowerShell을 열어 실행한다.

~~~powershell
Set-ExecutionPolicy -Scope Process Bypass
.\tools\ue5\Install-MMDGPlugin.ps1 -ProjectFile "D:\Games\MyGame\MyGame.uproject" -EngineRoot "C:\Program Files\Epic Games\UE_5.6"
~~~

스크립트는 원본 .uproject를 .mmdg-backup으로 백업하고, Plugins/MMDGMorphRuntime을 프로젝트에 복사한 뒤 플러그인을 활성화한다. 기존 Source 모듈/타깃 파일은 덮어쓰지 않는다.

## 컴파일

같은 스크립트에 -Build를 추가하면 Unreal Build Tool의 Windows Editor 타깃 빌드를 실행한다.

~~~powershell
.\tools\ue5\Install-MMDGPlugin.ps1 -ProjectFile "D:\Games\MyGame\MyGame.uproject" -EngineRoot "C:\Program Files\Epic Games\UE_5.6" -Build
~~~

빌드가 성공한 뒤 .uproject를 열고 Plugins 창에서 MMDG Morph Runtime이 활성화됐는지 확인한다. 이 스크립트는 엔진 버전별 API 호환성을 보증하지 않으며, 실제 빌드 결과가 성공 판정이다.

## 캐릭터 적용
1. PMX 변환 Skeletal Mesh를 임포트하고 캐릭터 Actor에 PMXMorphCommandComponent를 추가한다.
2. TargetMesh를 실제 SkeletalMeshComponent로 지정한다.
3. SourceToUnrealTransform에 검증된 PMX→Unreal 축/단위 변환을 설정한다. Identity 기본값을 검증 없이 사용하지 않는다.
4. tools/pmx_morph_manifest.py와 tools/pmx_morph_runtime.py로 명령 JSON을 만든다.
5. LoadCommandsFromFile 후 애니메이션 포즈가 평가된 시점에 ApplyCommands를 호출한다.

현재 분석된 Miharu 모델은 Bone Morph 33개, Material Morph 3개, Vertex Morph 0개다. 따라서 본/재질 Morph는 런타임 컴포넌트의 초기 경로로 전달할 수 있지만, Bone Morph는 현재 본 이름/공간 매핑에 맞춰 별도 포즈 검수가 필요하다. Vertex Morph 기능은 다른 모델에서 사전 생성·임포트된 같은 이름의 Unreal Morph Target에만 적용된다.

## 주의
- 스크립트는 사용자 PC의 Unreal Editor를 원격으로 실행하지 않는다. -Build는 해당 Windows PC에 설치된 Unreal Build Tool을 호출한다.
- 이 저장소에서는 Unreal 빌드나 실제 캐릭터 적용을 아직 실행하지 않았다.
- 원본 모델 파일과 텍스처는 저장소에 업로드하지 않는다.
