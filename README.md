# Modern Fantasy MMD RPG

Windows PC용 현대 판타지 오픈월드 3D 액션 RPG 프로젝트입니다.

## 확정된 방향
- 그래픽: 고품질 반실사 3D
- 세계관: 현대 판타지
- 카메라: 3인칭 자유 시점
- 엔진: Unreal Engine 5 계열 (정확한 마이너 버전은 설치 환경과 플러그인 호환성 확인 후 고정)
- 개발: C++ 중심, Blueprint 보조
- 첫 번째 마일스톤: 제공된 MMD 캐릭터 1종을 게임 런타임에 통합하고 이동 가능한 Windows 플레이어블 프로토타입 제작

## 현재 상태
이 저장소는 설계 및 MMD 분석/변환 파이프라인 준비 단계입니다. 사용자 제공 PMX 2종의 바이너리 구조 분석은 완료했으며, 분석 보고서는 [MMD 모델 분석](docs/MMD_MODEL_ANALYSIS.md)에 기록했습니다. 원본 모델/텍스처는 저장소에 포함하지 않았습니다. Unreal Engine 프로젝트 파일은 아직 없으므로, 엔진 임포트 성공이나 Windows 실행 파일 생성은 완료된 상태가 아닙니다.

## 문서
- [게임 디자인 문서](docs/GAME_DESIGN.md)
- [기술 아키텍처](docs/TECHNICAL_ARCHITECTURE.md)
- [MMD 캐릭터 통합 파이프라인](docs/MMD_PIPELINE.md)
- [업로드 모델 구조 분석](docs/MMD_MODEL_ANALYSIS.md)
- [개발 로드맵](docs/ROADMAP.md)

## Unreal Editor 빠른 연결
- [플러그인 설치·Windows Editor 빌드 안내](docs/UNREAL_EDITOR_QUICKSTART.md)
- PowerShell 자동화: `tools/ue5/Install-MMDGPlugin.ps1`

## 시작 조건
1. PMX 또는 PMD 모델과 모델에 포함된 텍스처를 준비합니다.
2. 모델의 게임 내 사용 및 수정/재배포 권한을 확인합니다.
3. 모델 파일을 이슈 또는 저장소의 별도 비공개 에셋 저장 공간으로 전달합니다. 공개 저장소에는 권리 확인 전 원본 모델을 커밋하지 않습니다.
4. 실제 Unreal Engine 버전, Blender 버전, 대상 하드웨어를 고정한 뒤 변환 테스트를 진행합니다.

## 품질 원칙
원본 MMD 모델을 보존하고 게임용 변환본을 별도 생성합니다. 본/표정/재질/헤어 및 의상 물리를 항목별로 검증하며, 시각적 결과가 확인되지 않은 상태에서 통합 완료라고 주장하지 않습니다.
