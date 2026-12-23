# 人物模型来源与许可证

`girl.glb` 由以下两部分组成：

## 1. 人体 / 眼睛 / 眉毛 / 长发基础网格 + 骨骼（第三方，CC0）

- 来源：Quaternius《Universal Base Characters》Standard（免费版）中的
  `Superhero_Female_FullBody` 与 `Hair_Long`（Rigged to Head Bone 版），
  官方页 https://quaternius.com/packs/universalbasecharacters.html ，
  经 itch.io 官方免费下载获取（2026-12-24）。
- 许可证：CC0 1.0 Universal（Public Domain Dedication）
  https://creativecommons.org/publicdomain/zero/1.0/
  随包 `License_Standard.txt` 原文确认 CC0；允许商用、修改与再分发，
  随公共仓库与 APK 分发均可，无需署名（此处署名为自愿记录）。
- 本项目对该网格做了修形（整体缩放至约 1.63m、躯干/四肢收细、下颌收窄、
  眼睛放大、眉毛压薄、长发加长）与贴图调整（浅肤色版提亮、腮红/唇色、
  头发贴图去条纹并染色），骨骼（含手指骨）沿用原 rig，另加裙摆/发尾弹簧骨。

## 2. JK 制服与发型附加网格（原创）

西装（含翻领/口袋/金纽扣）、白衬衫、红领结、格纹百褶裙、中筒袜、小皮鞋、
双马尾/单马尾发束、刘海/鬓发、格纹与布纹贴图均为本项目程序化原创生成，
不含任何现有游戏素材。

## 导入设置

`girl.glb.import` 中 `gltf/embedded_image_handling=2`（内嵌贴图）：
模式 0 会丢弃贴图，模式 1 会把贴图抽成散文件，均不要改回。
