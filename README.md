# 纸上拾珍 · Folio Treasures

八本可以翻动的小册子。翻到夹着卡片的那一页，轻点卡片，等吊坠晃停，再点一次读一小段文字。

<p align="center">
  <img src="Previews/01.jpg" width="48%" alt="字构之庭的山水纸与窗格挂坠">
  <img src="Previews/05.jpg" width="48%" alt="一日一宇宙的侧开星云袋">
  <img src="Previews/02.jpg" width="48%" alt="画间盛放的鸢尾与铜狮">
  <img src="Previews/08.jpg" width="48%" alt="词根森林的橡叶签与橡实">
</p>

**使用压缩包时，请先完整解压。** 双击 [index.html](index.html) 就能离线看八册，在「摊开册页」和「无字封面」之间切换。点大图可以放大，按左右方向键换册，Esc 退出大图。也可以直接打开 [Previews](Previews/) 查看内页图片。

| 册名 | 装帧细节 | Blender 文件 | PNG 封面 |
| --- | --- | --- | --- |
| 01 字构之庭 | 竹影、窗格玉坠、字卡 | [Jade Window](Blender/01-Jade-Window.blend) | [封面](Swift/ReadingFolioAssets/Covers/hanzi.png) |
| 02 画间盛放 | 鸢尾花袋、狮纹印章 | [卡袋](Blender/02-Garden-Cards.blend) · [印章](Blender/02-Garden-Seal.blend) | [封面](Swift/ReadingFolioAssets/Covers/aic.png) |
| 03 万象宝阁 | 蓝金拱廊、双耳瓶 | [Blue Amphora](Blender/03-Blue-Amphora.blend) | [封面](Swift/ReadingFolioAssets/Covers/met.png) |
| 04 金光长廊 | 郁金香、皮袋、瓷坠 | [Golden Gallery](Blender/04-Golden-Gallery.blend) | [封面](Swift/ReadingFolioAssets/Covers/rijksmuseum.png) |
| 05 一日一宇宙 | 月牙吊签、侧开星云袋 | [Lunar Atlas](Blender/05-Lunar-Atlas.blend) | [封面](Swift/ReadingFolioAssets/Covers/apod.png) |
| 06 星海航仪 | 双星图、行星挂坠 | [Star Compass](Blender/06-Star-Compass.blend) | [封面](Swift/ReadingFolioAssets/Covers/nasa.png) |
| 07 万语旅函 | 罗盘、邮票、信封 | [Travel Letters](Blender/07-Travel-Letters.blend) | [封面](Swift/ReadingFolioAssets/Covers/wiktionary.png) |
| 08 词根森林 | 橡叶签、橡实、弧口袋 | [Oak Roots](Blender/08-Oak-Roots.blend) | [封面](Swift/ReadingFolioAssets/Covers/wgd.png) |

## 在 Blender 中改模型

用 Blender 5.3 打开任一份 `.blend`。贴图已打包在文件里。初始视图是实体模式，切到「渲染预览」或用 F12 渲染，即可查看纸纹、墨色和金属材质。

八册都有摊开的模型。「画间盛放」的卡袋和印章各有一份工程，因此共有九个文件。「金光长廊」额外带有合册模型。要查看它，在大纲视图的过滤器里显示「在视图中禁用」和「禁用渲染」两列，关闭 `01 - Open book`，启用 `02 - Closed book` 的显示和渲染。选中合册物体后用小键盘句点聚焦，按需调整相机。

八张无字封面都是可以单独使用的透明 PNG，存放在 [Covers](Swift/ReadingFolioAssets/Covers/)。封面经生成式图像工具去字，部分细节经过重绘。内页保留字卡、吊签与印章上的装饰字样。

## 在 iPhone 上翻阅

用 Xcode 打开 [Swift/FolioTreasures.xcodeproj](Swift/FolioTreasures.xcodeproj/)，选择 **FolioTreasures** 和一台 iOS 17 或更高版本的 iPhone 模拟器，按 ⌘R。工程使用 Swift、UIKit 和 SceneKit，资源随包提供，无需联网、登录或安装 Blender。工程以 Xcode 26.6 编译验证。

1. 左右轻扫或点箭头选册，点封面或「翻开书册」。
2. 每册有三个跨页。第一和第三个跨页各有一张卡片，中间留白。左右滑动或点箭头翻页，印章随翻页抬起、落下。
3. 点卡片取出，再点一次展开试阅。「一日一宇宙」从侧边抽出，其他七册从上方抽出。
4. 依次点「回到卡片」「放回页中」「合上册子」。只想看卡片时，可以在取出后直接放回。

### 改成自己的小册子

- 在 `Swift/Source/Core/ReadingFolioModels.swift` 中改册名、配色和十六段示例文字。保留每册的 `id`，它负责匹配资源。
- 替换 `Swift/ReadingFolioAssets/Covers` 中的同名 PNG 即可换封面。册名由 `FolioGallery.swift` 单独绘制。离线图册的标题在 `index.html` 的 `books` 数组中。
- `OpeningView.swift` 处理手势和显示节奏。`Core` 下的 `ReadingFolioVolumeMotion.swift` 与 `ReadingFolioPaperCurl.swift` 控制书页和印章，`ReadingFolioCardMotion.swift` 和 `ReadingFolioCardScene.swift` 控制取卡、归袋与挂饰。
- 交互动效由 Swift 驱动。iOS 直接读取按册整理的 `volume` 和 `cards` 目录，各包含预制网格、贴图及资源清单。导入自己的工程时保留整个 `ReadingFolioAssets` 文件夹层级。已有 App 入口的项目请复用视图，保留自己的 `@main`。
- Blender 源文件和移动端预制资源可独立使用。修改模型不会自动更新 Swift 网格。本包不含自动导出工具。替换预制资源时请同时更新清单中的尺寸、网格信息和校验值。

## 署名与分享

署名使用 **纸上拾珍 Folio Treasures**。可供个人非商用使用、改编和分享。分享时请保留署名、许可和改动说明。原创美术及动效采用 CC BY-NC 4.0，Swift 与图册代码使用随附的非商用代码许可。详见 [LICENSE.md](LICENSE.md)。

`SHA256SUMS.txt` 列出了包内其余文件的校验值，可用于核对解压内容。
