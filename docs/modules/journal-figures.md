# 논문용 그림 다듬기

_2026-12-28 · 1차 구현 · 참고: [iris](https://github.com/JLSteenwyk/iris) (MIT, Jacob L. Steenwyk)_

## 1. 목적

ggplot2나 tidyplots로 그린 그림을 저널에 낼 최종 그림으로 다듬는다. 일은 두 가지로 나뉜다.

- **규격 맞추기** (기계적): 저널이 정한 폭(mm), 글자 크기(pt), 선 굵기, 패널 글자, 파일 형식에 맞춰 다시 그리고 내보낸다. 사람이 고르면 앱이 한다.
- **그림 검토와 개선** (판단): 개별 관측치가 보이는지, 분모와 결측이 드러나는지, 가장 오해되기 쉬운 부분이 어디인지 보고 고친다. 어시스턴트가 한다.

분석 모듈이 아니다. 데이터에서 새 결과를 내지 않고, 이미 있는 그림을 다룬다. [tidyplots 변환](tidyplots.md)과 같은 이유로 플롯 창의 도구다.

## 2. iris에서 가져오는 것과 빼는 것

iris는 17개 agent skill 묶음이다. 대부분은 LLM용 작업 지침이고, 코드는 거의 Python이다 (Python 약 50개, R 6개. R의 `figures.R`도 Python을 부른다). R Sage는 R 전용이므로 다음처럼 나눈다.

| iris | R Sage | 방법 |
| --- | --- | --- |
| `journal-profiles.csv`, `references/journals.md` (저널별 폭, pt, 패널 글자, 선·기호 최소값) | 플롯 창 저널 규격표 | CSV를 `rsageFigures/inst/journals.csv`로 옮김. 출처, 확인 날짜(2026-12-18), MIT 고지 유지 |
| ggpubfigs 테마(`theme_simple`, `theme_big_simple`, `theme_grid`), 색 구성(`friendly_pal`) | 논문용 막대의 테마·색 | ggpubfigs는 CRAN에 없음(GitHub 전용, MIT, ggplot2·grid만 의존). 테마와 색 몇 개를 `rsageFigures`에 고지와 함께 옮김. 문서에 넣는 코드는 R Sage 없이도 돌아야 하므로 테마 코드를 함께 넣는 방식은 §5에서 정함 |
| `preflight.py` (PDF의 글꼴, 글자 크기, 해상도 점검) | R 점검(`journal_check()`) | ggplot 객체에서 직접 계산. PDF를 다시 읽지 않음 |
| `review-figure`, `improve-figure`, `colorblind-friendly`, `journal-ready`, `show-individuals`, `iris` SKILL의 근거 검토 부분 | 어시스턴트 그림 지침 | R 전용으로 새로 씀. Python 명령, matplotlib 내용은 뺌 |
| CNS 렌더러, 일러스트, graphical abstract, infographic, atlas, figure 비교(`compare_proofs.py`) | 넣지 않음 | Python 전용. 필요하면 나중에 따로 |

## 3. 플롯 창 '논문용' 막대

### 쓰는 법

1. 그림을 플롯 창에 띄운다 (qmd 청크 실행).
2. 도구 막대의 **논문용** 아이콘을 누른다. 그림 아래에 막대가 생기고, 그림이 실제 인쇄 크기로 다시 그려진다. 문서는 그대로다.
3. 막대에서 고른다. 저장되는 설정은 이 네 가지뿐이다.
   - 저널: Nature, Science, Cell(잠정), 일반
   - 폭: 저널의 단 폭 (Nature 89·183mm, Science 57·121·184mm, Cell 85·114·174mm, 일반은 89·178mm)
   - 높이: 가로의 3:4(기본), 정사각, 1:2, 5:4 또는 mm 직접. 저널 최대 높이를 넘으면 실패로 표시
   - 테마: 단순(`theme_simple`), 큰 글자(`theme_big_simple`), 격자(`theme_grid`), 원래 테마 유지
4. 막대 오른쪽에 점검 배지가 뜬다 (§4). 누르면 무엇이 기준에 못 미치는지 보인다.
5. **내보내기**: PDF(cairo_pdf, cairo가 없는 Mac에서는 Quartz PDF, 글꼴 내장), SVG(svglite, 글자 편집 가능), TIFF/PNG(ragg, 600ppi). 파일은 프로젝트의 `figures/`에 청크 라벨 이름으로 저장.
6. **문서에 반영**: 청크에 테마 코드와 `ggsave()` 줄을 넣고 `fig-width`/`fig-height`를 인치로 맞춘다. diff 승인, ⌘Z 가능. tidyplots와 같은 `applyFigureConversion()` 흐름을 쓴다.
7. **어시스턴트에게 검토**: 그림, 청크 코드, 고른 저널 규격, 점검 결과를 어시스턴트 입력란에 채워 넘긴다 (§6).

색은 바꾸지 않는다 (iris 원칙: 기존 색 매핑 유지). 색각 친화로 바꾸고 싶으면 어시스턴트에게 맡긴다.

### 크기와 글자를 맞추는 법

- 그림 크기를 mm로 고정하고 `ragg::agg_png(width, height, units = "mm", res = 화면배율×96)`로 그린다. 플롯 창은 100%를 실제 크기로 보여 준다.
- 글자는 저널의 본문 pt에 맞춘다: `theme(text = element_text(size = pt))`, 축 눈금은 pt−1, 최소값 아래로는 내리지 않음. 패널 글자는 `panel_pt`, 대·소문자는 `panel_case`.
- 선 굵기: `linewidth`가 `min_stroke_pt`(0.5pt ≈ 0.18mm)보다 가는 레이어와 테마 선을 올린다.
- 패싯·patchwork 그림은 패널 글자를 `patchwork::plot_annotation(tag_levels = "a"/"A")`로 단다. 단일 그림은 달지 않는다.
- tidyplots 그림은 ggplot 객체이므로 같은 방법을 쓴다. 다만 `adjust_size()`가 패널 크기를 고정하므로 먼저 `adjust_size(width = NA, height = NA)`를 붙인다.

## 4. 점검 (`rsageFigures::journal_check(plot, profile, width_mm, height_mm)`)

ggplot을 고른 크기로 `ggplot_gtable()`해 실제 값을 읽는다. 결과는 통과·주의·실패 목록이다.

| 항목 | 기준 (profile 열) | 읽는 곳 |
| --- | --- | --- |
| 가장 작은 글자 | `min_pt` 이상, `max_pt` 이하 | 테마 요소 + `geom_text`/`geom_label` 크기(mm→pt) |
| 폭 | `widths_mm` 중 하나 | 고른 값 |
| 높이 | `max_height_mm` 이하 | 고른 값 |
| 선 굵기 | `min_stroke_pt` 이상 | 레이어 `linewidth`, 테마 선 |
| 점 크기 | `min_marker_pt` 이상 | 레이어 `size` |
| 패널 글자 | 패널이 여럿이면 있음, `panel_case` | patchwork tag, 패싯 수 |
| 글꼴 | 내장 가능한 글꼴(Arial/Helvetica 권장) | `systemfonts::match_fonts()` |
| 흑백에서 구별 | 색 말고도 모양·위치·라벨로 구별되는지 | 색 매핑만 있고 shape/linetype이 없으면 주의 |

점검 결과는 "저널 제출 가능"을 뜻하지 않는다. 배지 문구도 "규격 점검"으로 하고, 최신 저자 지침은 사람이 확인한다고 적는다 (iris와 같은 태도).

## 5. 문서에 넣는 코드

R Sage 없이도 같은 그림이 나와야 한다 (tidyplots 변환과 같은 원칙). 그래서 문서에는 평범한 ggplot2 코드만 넣는다.

```r
#| label: fig-growth
#| fig-width: 3.5   # 89 mm
#| fig-height: 2.6
p <- ggplot(...) + ... +
  theme_classic(base_size = 7, base_family = "Arial") +   # Nature 89 mm
  theme(axis.line = element_line(linewidth = 0.25))
p
ggsave("figures/fig-growth.pdf", p, width = 89, height = 66, units = "mm", device = cairo_pdf)
```

- PDF 장치는 `pdf_device()`가 고른다. CRAN의 macOS용 R은 XQuartz가 없으면 cairo를 못 읽으므로("failed to load cairo DLL"), 그때는 `device = function(filename, ...) grDevices::quartz(type = "pdf", file = filename, ...)`를 넣는다. Quartz도 Arial과 Apple SD Gothic Neo를 내장한다 (2026-12-28 Mac 확인). 둘 다 없으면 `grDevices::pdf`.

- ggpubfigs `theme_simple()`/`theme_grid()`는 저널 글자 크기로 줄여 `theme_bw() + theme()`로 풀어 넣는다. GitHub 패키지를 설치할 필요가 없다.
- 원래 청크의 테마 호출은 지우지 않고 뒤에 덧붙인다. ggplot은 나중 테마가 이긴다.

## 6. 어시스턴트 그림 지침

지금 어시스턴트(claude CLI)는 외부 skill을 끄고 R Sage 도구만 쓰므로 iris skill을 그대로 설치하지 않는다. 대신 R Sage가 지침을 가진다.

- 새 도구 `get_figure_guide(topic)`: topic은 `review`(검토), `improve`(개선), `colorblind`(색각), `journal`(저널 준비), `individuals`(개별 관측치). 지침은 `packages/host/src/assistant/figure-guide.ts`에 R 전용으로 새로 쓴 짧은 영어 글(주제마다 2KB 안팎)이다. 머리에 iris 지침을 요약·번안했다고 밝힌다.
- 시스템 프롬프트에 한 줄: 사용자가 그림을 논문용으로 다듬거나 검토해 달라고 하면 `get_figure_guide`를 먼저 읽고, `get_plot`으로 그림을 본다.
- 지침의 핵심 (iris에서):
  - 검토는 가장 큰 오독 하나부터 말한다. 수치·집단·단위·불확실성은 바꾸지 않는다.
  - 독립 단위, 짝, 분모, 제외, 결측을 확인하고 드러낸다. 점을 숨기는 요약만 있으면 개별 점을 함께 보인다.
  - 측정 좌표를 jitter하면 밝힌다. 동점은 개수로 보인다.
  - 색만으로 구별하지 않는다 (모양·위치·라벨). 색각 확인은 `colorspace::deutan()/protan()/tritan()`으로 시뮬레이션한 그림을 `get_plot`으로 본다.
  - 캡션과 대체 텍스트를 함께 낸다. 쓰인 패키지와 버전을 Methods 문장으로 준다 (ggplot2, ggpubfigs를 썼으면 Steenwyk & Rokas 2021).
  - 고친 코드는 run_r로 그려 보고, 숫자가 같은지 `rsageFigures::check(before, after)`로 확인한다.
- 플롯 창의 '어시스턴트에게 검토'는 입력란에 "이 그림을 Nature 89mm 기준으로 검토해 줘" 같은 문장과 점검 결과를 채운다. 보내기는 사람이 누른다.

## 7. 구조

```
플롯 창 "논문용" ─▶ host figures.journal ─▶ R: rsageFigures::journal_json(code, profile, width, height, theme)
                                               capture()          청크를 자식 환경에서 실행 (tidyplots와 공유)
                                               journal_apply()    크기·글자·선·패널 글자 적용
                                               journal_check()    점검
                     ◀── 결과 JSON + 새 그림(.rds) + 문서용 코드 ──
내보내기 ─▶ host가 ggsave() 실행 (cairo_pdf 또는 quartz / svglite / ragg). 실패해도 세션의 플롯 장치에는 그리지 않음
문서에 반영 ─▶ applyFigureConversion() ─▶ diff 승인
어시스턴트에게 검토 ─▶ useAssistant.draft(문장 + 점검 결과)
```

- R: `r-packages/rsageFigures/R/journal.R`, `inst/journals.csv`, `inst/LICENSE.iris`(MIT 고지). Suggests에 svglite, systemfonts, patchwork, colorspace 추가.
- host: `packages/host/src/figures.ts`에 `journal` 요청, `assistant/tools.ts`에 `get_figure_guide`.
- UI: `PlotsPanel.tsx`에 아이콘 하나와 막대. 막대 모양은 tidyplots 변환 막대와 같게 (선택 상자 셋, 배지, 버튼 셋).

## 8. 단계

1. **R 핵심**: 규격표, `journal_apply()`, `journal_check()`, 문서용 코드 생성, 테스트 (예제 qmd에 막대·상자·점·패싯·patchwork·tidyplots 그림).
2. **플롯 창 막대와 내보내기, 문서에 반영**. Mac 확인: WKWebView에서 실제 크기 표시, 한글 축 제목의 PDF 글꼴 내장.
3. **어시스턴트 지침**과 `get_figure_guide`, '어시스턴트에게 검토' 버튼.
4. 나중에: 플롯 창 색각 시뮬레이션 보기, 여러 그림을 한 판(patchwork)으로 묶는 도구.

## 9. 정한 기본값 (2026-12-28, 바꾸기 쉬움)

- 테마는 풀어 쓴 `theme_bw() + theme()`로 넣는다 (`journal_code()` 한 곳).
- 글꼴은 Arial. 축 제목·눈금·범례·라벨에 한글이 있으면 Apple SD Gothic Neo(없으면 Noto Sans KR, 나눔고딕 순)로 바꾸고 알린다 (`korean_family()`). `family` 옵션으로 바꿀 수 있다.
- 내보내기와 `ggsave()` 폴더는 `figures/` (`dir` 옵션).

## 10. 확인

- R: `r-packages/rsageFigures/tests/testthat/test-journal.R` (규격표, 코드 생성과 단독 실행, 숫자 보존, 글자·선·점·높이·폭 점검, 흑백 구별, patchwork 패널 글자, tidyplots, 한글 글꼴, 내보내기 크기).
- TS: `packages/ui/test/journal.test.ts` (문서 반영과 청크 옵션), `packages/host/test/figure-guide.test.ts`, `packages/host/test/figures.test.ts` (세션에서 실행, 내보내기 경로 제한).
- Mac 확인(Mac 스레드): 플롯 창 100%에서 실제 크기, 막대 모양, Arial과 한글 글꼴로 PDF 내보내기(글꼴 내장), 문서에 반영 후 `quarto render`.
