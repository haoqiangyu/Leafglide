<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Mac에서 로컬 Markdown 문서를 읽고 Finder에서 스페이스 바로 미리 보세요.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>macOS용 다운로드</strong></a> ·
  <a href="../Resources/ko.lproj/Guide.md">사용 설명서</a> ·
  <a href="../README.md">다른 언어</a>
</p>

![Leafglide에서 목차, 표, Swift 코드가 포함된 별 관측 노트를 읽는 모습](reading.png)

Leafglide는 macOS 14 이상에서 실행되는 읽기 전용 Markdown 뷰어입니다. 계정을 만들거나 문서를 가져올 필요 없이 로컬 파일을 바로 엽니다. Apple Silicon과 Intel Mac 모두 같은 설치 파일을 사용합니다.

## 시작하기

1. DMG를 열고 Leafglide를 응용 프로그램 폴더로 드래그한 다음 그곳에서 한 번 실행하세요.
2. **⌘O**로 파일을 열거나 **⇧⌘O**로 폴더를 여세요. 위 화면에 나온 [별 관측 노트](山间观星笔记.md)로 시작해도 좋습니다.
3. **⌘, → 일반 → 언어**에서 언어를 바꾸고 **도움말 → 사용 설명서**에서 해당 언어의 안내를 읽을 수 있습니다.
4. **Leafglide → 기본 앱 및 훑어보기…**에서 이중 클릭으로 열 앱과 Finder의 훑어보기 확장 프로그램을 각각 설정하세요. 훑어보기는 시스템 언어를 따릅니다.

## 읽기와 검색

- 목차에서 원하는 섹션으로 이동하고 **⌘F**로 검색하세요. **⌘[**로 읽던 곳으로 돌아옵니다. 폴더를 열지 않아도 사이드바의 **파일**에서 현재 윈도우의 문서를 전환할 수 있습니다. 마지막 윈도우를 닫으면 앱이 종료됩니다.
- **⌘/**로 본문과 원문을 전환하세요. 각주, 수식, Mermaid 다이어그램을 읽고 넓은 표를 가로로 스크롤하거나 셀과 표 전체를 복사할 수 있습니다.
- **⇧⌘E**로 외부 편집기를 여세요. 저장하면 문서가 새로 고쳐지고 읽던 위치를 다시 찾습니다. 읽기 기록은 Mac에 저장되며 설정에서 지울 수 있습니다.

앱은 32 MiB 이하의 UTF-8 파일을 지원합니다. 줄 수가 너무 많거나 구조가 복잡하면 열리지 않을 수 있습니다. 훑어보기는 큰 파일을 부분적으로 불러오므로 스크롤 위치가 근사치로 표시되고 구간 경계의 표나 코드가 다르게 보일 수 있습니다. 수식과 다이어그램은 원문으로 표시됩니다.

## 소스에서 빌드하기

전체 Xcode, Node.js, npm, Python 3가 필요합니다. 처음 빌드할 때 [Swift](../Package.resolved)와 [npm](../package-lock.json) 의존성을 내려받으려면 인터넷에 연결해야 합니다.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

기본 빌드는 현재 Mac용으로 로컬 서명됩니다. 두 아키텍처용으로 빌드하려면 `LEAF_UNIVERSAL=1 Scripts/build.sh`를 실행하세요. `python3 -B Scripts/verify_bundle.py dist/Leafglide.app`으로 앱 번들을 확인하고 `Scripts/test.sh`로 테스트를 실행합니다.

## 피드백 및 라이선스

[문제를 제보할 때](https://github.com/haoqiangyu/Leafglide/issues)는 macOS 버전, 프로세서 종류, 재현 방법을 알려 주세요. 가능하면 개인 경로와 민감한 정보를 제거한 짧은 Markdown 예시를 첨부해 주세요.

Leafglide에는 [GNU GPL 버전 3만](../LICENSE) 적용됩니다. [소스 및 라이선스 안내](../COPYING.md)를 확인하세요. [타사 구성 요소와 서체](../Resources/ThirdParty.json)는 각각의 라이선스를 따릅니다.
