# Leafglide

Mac에서 로컬 Markdown 문서를 읽고 Finder에서 스페이스 바로 미리 보세요.

[공식 웹사이트](https://leafglide.app/ko/) · [macOS용 다운로드](https://github.com/haoqiangyu/Leafglide/releases/latest) · [사용 설명서](../Resources/ko.lproj/Guide.md) · [다른 언어](../README.md#languages)

## 설치

Leafglide는 macOS 14 이상에서 실행되는 읽기 전용 Markdown 뷰어입니다. 계정을 만들거나 문서를 가져올 필요 없이 로컬 파일을 바로 엽니다. Apple Silicon과 Intel Mac 모두 같은 설치 파일을 사용합니다.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · DMG를 열고 Leafglide를 응용 프로그램 폴더로 드래그한 다음 그곳에서 한 번 실행하세요.

Leafglide 메뉴의 **기본 앱 및 훑어보기…** 항목에서 이중 클릭으로 열 앱과 Finder의 훑어보기 확장 프로그램을 각각 설정하세요. 훑어보기는 시스템 언어를 따릅니다.

## 읽기와 검색

| 작업 | 단축키 |
| --- | --- |
| 파일 열기 | `⌘O` |
| 폴더 열기 | `⇧⌘O` |
| 폴더에서 파일 이름과 본문 검색 | `⇧⌘F` |

![Leafglide에서 목차, 표, Swift 코드가 포함된 별 관측 노트를 읽는 모습](reading.png)

[별 관측 노트](山间观星笔记.md)

`⌘/`로 본문과 원문을 전환하세요. 각주, 수식, Mermaid 다이어그램을 읽고 넓은 표를 가로로 스크롤하거나 셀과 표 전체를 복사할 수 있습니다.

`⇧⌘E`로 외부 편집기를 여세요. 저장하면 문서가 새로 고쳐지고 읽던 위치를 다시 찾습니다. 읽기 기록은 Mac에 저장되며 설정에서 지울 수 있습니다.

**⌘, → 일반 → 언어**에서 언어를 바꾸고 **도움말 → 사용 설명서**에서 해당 언어의 안내를 읽을 수 있습니다.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** 앱은 큰 UTF-8 파일을 필요에 따라 구간별로 불러옵니다. 줄 수가 너무 많거나 구조가 복잡하면 열리지 않을 수 있습니다. 훑어보기는 큰 파일을 부분적으로 불러오므로 스크롤 위치가 근사치로 표시되고 구간 경계의 표나 코드가 다르게 보일 수 있습니다. 가능한 경우 수식과 Mermaid 다이어그램을 렌더링합니다.

## Homebrew · 업데이트

- **업데이트** · `brew update` → `brew upgrade --cask leafglide`
- **DMG로 설치한 동일한 앱을 Homebrew로 관리하기** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## 소스에서 빌드하기

전체 Xcode, Node.js, npm, Python 3가 필요합니다. 처음 빌드할 때 [Swift](../Package.resolved)와 [npm](../package-lock.json) 의존성을 내려받으려면 인터넷에 연결해야 합니다.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## 피드백 및 라이선스

[문제를 제보할 때](https://github.com/haoqiangyu/Leafglide/issues)는 macOS 버전, 프로세서 종류, 재현 방법을 알려 주세요. 가능하면 개인 경로와 민감한 정보를 제거한 짧은 Markdown 예시를 첨부해 주세요.

Leafglide에는 [GNU GPL 버전 3만](../LICENSE) 적용됩니다. [소스 및 라이선스 안내](../COPYING.md)를 확인하세요. [타사 구성 요소와 서체](../Resources/ThirdParty.json)는 각각의 라이선스를 따릅니다.
