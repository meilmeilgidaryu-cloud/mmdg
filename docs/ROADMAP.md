# 개발 로드맵 — Godot 4.8

## M0 — 엔진 및 호스트 러너 기반
- [x] Godot 4.8 프로젝트 생성
- [x] Windows GitHub-hosted runner 빌드 workflow 추가
- [x] Windows Desktop export preset 추가
- [x] 기본 3인칭 플레이어 / 카메라 / 이동 / 점프 구현
- [ ] 첫 Windows 빌드 아티팩트 확보
- [ ] 사용 모델의 사용·수정 권한 확인

## M1 — MMD 캐릭터 통합
- [x] PMX/PMD 구조 분석 도구
- [x] PMX 메시/스켈레톤 sidecar 추출
- [x] GLB 스켈레탈 메시 생성기 초기 구현
- [ ] 사용자 승인 캐릭터 GLB 임포트
- [ ] 본 축/스케일 및 웨이트 검수
- [ ] Bone Morph → Skeleton3D 포즈 어댑터
- [ ] Material Morph → ShaderMaterial 파라미터 매핑
- [ ] Vertex Morph → glTF blend shape 변환
- [ ] Idle / Walk / Run / Jump 애니메이션 연결
- [ ] 헤어/의상 물리 프로토타입

## M2 — 플레이어 기본기
- [x] 3인칭 카메라
- [x] 이동/달리기/점프
- [x] 충돌/낙하/착지 기반
- [ ] AnimationTree 상태 블렌딩
- [ ] Windows 빌드 플레이 확인

## M3 — 액션 전투
- [ ] 공격/피격 인터페이스
- [ ] 근접 공격 또는 마법 투사체
- [ ] 적 AI 기본 상태
- [ ] 체력/피해/회피

## M4 — 현대 판타지 수직 슬라이스
- [ ] 소규모 도심 맵
- [ ] 이계 균열 공간
- [ ] 조명/환경/오디오
- [ ] HUD 및 상호작용
- [ ] 저장/불러오기

## M5 — 오픈월드 확장
- [ ] 월드 구역 설계 및 스트리밍
- [ ] NPC/퀘스트/성장/장비
- [ ] 지역 콘텐츠 확장
- [ ] 대상 PC 프로파일링 및 최적화

## 개발 원칙
사용자가 별도로 요청하지 않는 한 테스트 작업은 수행하지 않는다. GitHub Actions는 현재 Windows 빌드 및 패키징에 사용하며, 실행 파일 생성 여부와 실제 화면 품질은 구분해 보고한다.
