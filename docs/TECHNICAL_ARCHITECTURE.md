# 기술 아키텍처 (초안)

## 엔진 결정 정책
Unreal Engine 5 계열을 채택한다. 특정 마이너 버전은 MMD 변환 도구, 플러그인, Windows 빌드 환경의 호환성을 확인한 뒤 고정한다. 프로젝트 파일이 생성되기 전에는 엔진 버전을 임의로 확정하지 않는다.

## 모듈 경계
- Character: 플레이어 캐릭터, 입력, 이동, 상태
- Camera: 3인칭 자유 시점, 충돌 처리
- Animation: 상태 머신, 모션 블렌딩, 모프 제어
- Combat: 공격, 피격, 피해, 쿨다운
- World: 테스트 맵, 상호작용 지점, 월드 로딩
- AI: 적 캐릭터 상태 및 행동
- UI: HUD, 메뉴, 설정
- Save: 설정 및 진행 데이터

## 권장 Unreal 구성
- Enhanced Input: 입력 액션/매핑
- Character Movement Component: 기본 지상 이동
- Spring Arm + Camera: 3인칭 카메라
- Animation Blueprint: 이동 상태 및 블렌딩
- Control Rig: 필요 시 본 보정
- Morph Targets: MMD 표정 변환 결과
- Physics Asset / Chaos: 충돌 및 보조 물리
- UMG: HUD와 메뉴
- SaveGame: 로컬 저장

## 에셋 파이프라인
원본 PMX/PMD 및 텍스처 → Blender/MMD Tools 검수 → 게임용 리깅/재질 정리 → FBX 또는 검증된 교환 포맷 → Unreal Skeletal Mesh/Animation/Morph Target → 런타임 검수.

모델별 변환 설정과 검수 결과를 기록한다. 자동 변환만으로 원본의 모든 MMD 기능이 완벽히 보존된다고 가정하지 않는다.

## 품질 게이트
1. 메시/텍스처 누락 없음
2. 스켈레톤 방향과 스케일 정상
3. 관절 변형 및 웨이트 정상
4. 얼굴 모프/눈/입 검증
5. 애니메이션 루프 및 발 미끄러짐 검증
6. 헤어/의상 물리 안정성 검증
7. 게임 내 조명에서 재질 확인
8. Windows 패키징 및 실행 검증

## 테스트 계층
- 에셋 검사: 파일 존재, 텍스처 참조, 폴더 구조
- 자동화 테스트: 이동/상태/전투 로직
- 기능 테스트: 카메라 충돌, 입력, 애니메이션
- 시각 검수: 모델 외관, 재질, 표정, 물리
- 패키징 테스트: Windows Development 빌드 실행

## 저장소 정책
- 소스/설정/문서/자동화 스크립트는 Git으로 관리
- 대용량 바이너리 에셋은 Git LFS 또는 별도 비공개 배포 경로 검토
- 사용 권한이 확인되지 않은 MMD 원본은 공개 저장소에 업로드하지 않음
- 생성된 빌드는 Actions 아티팩트 또는 릴리즈로 분리
