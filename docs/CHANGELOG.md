# 变更记录

## 3.0.7
- 不再修改正文视图宽度：列数 / pty 全程不变，因此 SwiftTerm 不会重排历史输出。
- 左右空白改用 `textContainerInset`（8pt），行宽用逐字符 `NSKernAttributeName`
  压到 `可用宽 / 列数`，整行宽度精确等于可用宽。
- 修复 3.0.6 的丢字：改列数会触发 pty resize，SwiftTerm 3.0b1 重排时在换行边界吃掉 1–2 个字符。

## 3.0.6
- 正文视图按「整数格」对齐并居中（此版会改列数，已废弃）。

## 3.0.5
- 碰 `layoutManager` 让 `UITextView` 回落到 TextKit 1；全角字符负字距把中文压回 2 格。

## 3.0.4
- 拦 `UITextView.setAttributedText:`，给连续全角字符加负字距。

## 3.0.3
- 正文视图收窄 + 左右 3pt 留白 + 按字符换行 + 列数重算。

## 3.0.2
- 正式版：地球键常量补丁 + 运行时 keyboardType 钉成 `.default`；键盘工具栏按键盘真实宽度等比收缩。

## 3.0.1
- 首个修复包：键盘左下角地球键不显示。
