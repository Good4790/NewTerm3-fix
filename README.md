# NewTerm 3 Beta 汉化版 3.0.7（键盘 + 正文不裁字不丢字修复版）

包名 `ws.hbang.newterm33`，版本 `3.0.7`，架构 `iphoneos-arm64e`，成包文件名 `NewTerm3_3.0.7_arm64e.deb`
（此后统一叫 `NewTerm3_<版本>_arm64e.deb`）。
在官方 3.0~beta1-2048 汉化包基础上改了三处：**键盘左下角地球键**、**键盘上方工具栏宽度**、**终端正文两侧被裁**。
不依赖任何注入器 / 越狱插件加载器：dylib 以 `LC_LOAD_WEAK_DYLIB` 挂进主程序头部，
加载失败也不影响 App 启动。

---

## 一、地球键不显示

### 现象
终端里必须点右上角「钥匙」（密码管理器）后，26 键键盘左下角才出现地球/表情切换键。

### 根因
`NewTerm.TextInputBase` 的 `keyboardType` 默认值写死成了 `asciiCapable`。
`asciiCapable` 只允许 ASCII 输入模式，中文拼音 / 表情键盘都不满足，系统直接隐藏地球键；
钥匙弹出的 SwiftUI 文本框是 `.default`，所以点它的瞬间才出现。

```
符号 _$s7NewTerm13TextInputBaseC12keyboardTypeSo010UIKeyboardG0Vvpfi
0x1000d16b4: 28 00 80 52   mov w8, #1      ; asciiCapable
```

### 修复（双保险）
1. **改常量**：`0x1000d16b4` `28 00 80 52` → `08 00 80 52`（`.default`）。
   脚本 `patch_keyboard_globe.py` 按符号名自动定位，幂等，支持 `--dry-run`。
2. **运行时**：`NewTermGlobeFix.dylib` 把 `UITextField` / `UITextView` /
   `_TtC7NewTerm13TextInputBase` 的 `keyboardType` 的 getter 与 setter 都钉成 `.default`，
   覆盖设置页、密码管理器等独立 responder。
3. **密码框不动**：`isSecureTextEntry == YES` 时直接调用系统原实现，
   保持 AutoFill 强密码建议的原有行为。

---

## 二、键盘上方工具栏比键盘宽

### 现象
工具栏（ctrl / esc / tab / del / 复制 / 粘贴 / ←↓↑→）比键盘宽，两侧按键被裁掉半个圆角。

### 根因
工具栏被放在比键盘更宽的容器里（窗口 402 / 键盘 393 这种 9pt 差很常见），
而 SwiftUI 的内容宽度是写死的，`KeyboardToolbarInputView.layoutSubviews`
（0x1000d87ac）又完全不碰 hosting view 的 frame —— 所以等它自己重排永远不会对齐。

### 修复
不猜宽度，直接量：

1. 从 `UIKeyboardFrameEndUserInfoKey` 拿键盘真实矩形（屏幕坐标），
   经 `convertRect` 两级换算（屏幕 → 窗口 → 工具栏父视图），
   把工具栏的 `x` / `width` 直接设成键盘矩形，与键盘左边缘严丝合缝。
2. 拿不到键盘矩形时兜底：取「父容器宽 / 屏幕宽 / `UIKeyboardLayoutGuide` 宽 /
   兄弟键盘视图宽 / 上次通知宽」的最小值。
3. SwiftUI 内容（`HostingView`）若比目标宽：
   关掉整棵子树的 `clipsToBounds`（否则裁剪发生在 SwiftUI 容器上，外面怎么缩都补不回）→
   把 hosting `bounds` 摊到内容真实宽度 → 整体等比缩到 `(键盘宽 - 6)` 并居中。
4. `SwiftTerm.TerminalAccessory` 那排按钮按总宽等比压缩
   （反汇编 0x1001db528：从右往左按现有宽度累加，不会自己收）。
5. 键盘出现/变化后 1.5 秒（90 帧 `CADisplayLink`）逐帧重贴，打赢 Auto Layout 的后续布局。

---

## 三、终端正文两侧被裁（3.0.5–3.0.7 修复）

### 现象
跑长输出（如插件状态报告）时，正文每一行右侧都少一截字符，中文行尤其明显，
看起来像「两边被边框挡住」；带中文的行还会在行尾折出一两个孤零零的字符。

### 先排掉的三个错误假设（3.0.2 / 3.0.3 / 3.0.4 试过，都不够）
- ~~正文视图比窗口宽~~：收窄到「可视宽 − 6pt」后依然裁。
- ~~按词换行导致长串溢出~~：改成按字符换行后根因没动。
- ~~只修全角字符推进宽度~~：3.0.4 加了负字距，但 iOS 16 上这些 `textContainer` 层面的改动整体失效（见下），
  所以字距改了也没生效。

### 根因一：iOS 16 上排版引擎被换成了 TextKit 2

App 用 `TerminalTextView(frame:textContainer: nil)` 创建正文视图，并且整套排版假设都写在
`NSTextContainer` 上（`lineBreakMode = .byClipping`、容器宽度跟视图走）。iOS 16 的 `UITextView`
在 `textContainer: nil` 时默认创建 TextKit 2 栈，`textContainer` 只是个兼容壳：
`lineBreakMode`、`size`、`widthTracksTextView` 基本不参与实际排版，超宽的行不折行、直接按视图边界裁掉。
所以 3.0.2～3.0.4 里所有改 `textContainer` 的动作（含按字符换行）在真机上都是空转。

### 根因二：全角字符（中文）推进宽度不是 2 格

正文是 `NewTerm.TerminalTextView`（`UITextView`），内容由 `StringSupplier` 拼出来：
按 `terminal.cols` 逐格循环，普通字符占 1 格，全角字符占「字符本体」+ 一个续格（SwiftTerm 里是 `\0`，
`StringSupplier` 写成空格）。整行逻辑宽度 = `cols × cell`。

`cell` 是 `FontMetrics` 用 `CTLine` 量字母 `A` 得到的排版宽度（这台机器约 **6.1pt**）。
而 `StringSupplier` 完全不管宽字符的实际字形推进：本机一个中文的「字形 + 续格空格」
实测约 **16.2pt**，也就是 **2 格的位置被画成 2.65 格**，每个汉字多出约 0.65 格。

一行 10 个汉字就多出约 4pt × 10 = 40pt，于是：

- 行尾的字符被右边界裁掉（右侧“遮挡”）；
- 改成按字符换行后，被挤出来的那 1–2 个字符折到下一行（左右同时显得错位）。

`updateScreenSize()` 只按 `textView.frame.width / cell` 算列数，它认为每格都是 `cell` 宽，
所以无论把视图收多窄，只要行里有中文就必然越界——**留白和 frame 都救不了**。

### 修复（3.0.5）：先把排版引擎拉回 TextKit 1，再修宽度
0. **回流到 TextKit 1（这一步是关键）**：
   `TerminalTextView(frame:textContainer: nil)` 在 iOS 16 上默认创建 **TextKit 2** 排版栈，
   而 `textContainer.lineBreakMode / size / widthTracksTextView` 在 TextKit 2 下基本不参与排版，
   超宽的行不折行、直接被边界裁掉。碰一次 `layoutManager`（Apple 官方的兼容回落路径）
   让 `UITextView` 回到 TextKit 1，容器语义才恢复，后面几步才有意义。
   切换放在下一个主队列循环里做一次，避免在布局中途换引擎，切换后重设属性并重新排版。
1. **宽字符宽度归一**：拦 `UITextView.setAttributedText:`，
   遍历正文的字体分段，对每一段连续的全角字符（CJK / 假名 / 谚文 / 全角符号，含 `0x2E80–0xA4CF`、
   `0xAC00–0xD7A3`、`0xF900–0xFAFF`、`0xFE30–0xFE6F`、`0xFF00–0xFF60` 等）
   加 `NSKernAttributeName = cell − 全角字形推进`。
   字距是运行时按字体实测出来的（`CTLine` 量 `A` 与 `中`），换字体、换字号会自动跟着变；
   加完之后「中文 + 续格空格」正好 2 格，整行回到 `cols × cell`，不再越界。
2. **正文收进可视区 + 左右 3pt 留白**：在 VC 的 `viewWillLayoutSubviews`、
   `TerminalKeyInput.layoutSubviews`、`TerminalTextView.layoutSubviews` 三个时机收边；
   `textContainer.widthTracksTextView = YES`，容器宽度始终等于视图宽度。
3. **列数主动重算**：App 的 `updateScreenSize()` 只在
   `viewWillLayoutSubviews` / `viewSafeAreaInsetsDidChange` / `traitCollectionDidChange` 里跑，
   而且读的是当时的 `textView.frame.width`。宽度被改掉后它不会自己再算一次，
   于是列数还按旧宽度（多一格）走。改完宽度后主动调一次
   `viewSafeAreaInsetsDidChange`（Swift 实现里就是 `updateScreenSize`），把列数刷成新宽度对应的值。
4. `lineBreakMode = NSLineBreakByCharWrapping` 作为兜底：万一某行仍超宽，按字符折行而不是被裁。
5. 布局后 1.5 秒（90 帧）逐帧复核，防止 Auto Layout 后续把宽度改回去。

### 3.0.6 的弯路：改宽度 = 改列数 = 让 SwiftTerm 重排历史输出

3.0.6 把正文视图宽度改小（整格对齐 + 居中），屏幕上是好看了，但代价是：
`updateScreenSize()` 按新宽度算出新列数（60），接着 resize pty（SIGWINCH），
SwiftTerm 3.0b1 在重排已有输出时会把换行处的字符吃掉。
用户截图里 `…DynamicLibrarie` 后面直接接 `没有 DNSFastSB`（少了 `s:`）、
`…DNSFastSB.pli` 后面直接接 `com.apple.UIKit`（少了 `st →`），就是重排丢字。
规律：每次改列数，换行边界都会掉 1–2 个字符。

### 修复（3.0.7）：一个列数都不改，靠「逐字符字距 + 左右内边距」

结论：**列数 / pty 全程不动**（视图宽度保持 App 原生的 393pt → 64 列，和官方包一致），
左右空白和行宽都用排版层解决：

1. **左右留白用 `textContainerInset`**：`left = right = 8pt`。
   视图边界没变，所以 `updateScreenSize()` 仍然算出 64 列，pty 不会 resize，没有重排、不会丢字；
   正文却从 8pt 起排，右侧到 384pt 结束，两侧都是干净空白。
2. **整行压到可用宽**：可用宽 = `bounds − 2×8 − 1`（1pt 余量防顶边），
   列数从正文首行读取（`StringSupplier` 每行恰好 cols 个字符加一个换行符），
   目标格宽 `effCell = 可用宽 / cols`（这台机器 = 376 / 64 ≈ **5.875pt**）。
3. **逐字符设 `NSKernAttributeName`**：`kern = effCell − 该字符的推进宽`。
   ASCII 用实测单格（≈6.138pt，kern ≈ −0.26），中文等全角用实测全角推进（≈12.28pt，kern ≈ −6.4），
   其它符号（`€`、`×`、`·`）实测一次后缓存。整行宽度于是**精确等于可用宽**，
   既不会多出半格被裁，也不会因为中文是 2.65 格而溢出。
   同字距的连续字符合成一段一次性写入，刷新时不做逐字符 attribute。
4. 仍然保留 TextKit 1 回落（否则 `textContainerInset` 和 `lineBreakMode` 在 TextKit 2 下都不生效）。

代价：字距比原生紧约 4%，字形本身大小不变。换来的是「两侧各 8pt 空白 + 一个字符都不丢」。
若想回到原生字距（贴边但完整），把 `kTermInset` 改成 0 重新编译即可。

---

## 四、包内改动

| 路径 | 改动 |
| --- | --- |
| `Applications/NewTerm.app/NewTerm` | 4 字节常量补丁 + 一条 `LC_LOAD_WEAK_DYLIB`（ncmds 61→62，sizeofcmds 6840→6904），写在头部空隙，体积不变 |
| `Applications/NewTerm.app/NewTermGlobeFix.dylib` | 新增，唯一的新文件，约 90 KB，arm64 |
| `Applications/NewTerm.app/Info.plist` | `CFBundleShortVersionString` → `3.0.7`（`CFBundleVersion` 仍为 11） |

其余文件与原包逐一致（包内 745 个条目 = 原包 744 + 1 个 dylib，`dpkg-deb -c` 口径）。二进制与 dylib 均已用 `ldid -S` 重签，
不写日志、不落文件、无弹窗。

## 五、编译与打包

```bash
SDK=/home/user/theos/sdks/iPhoneOS16.5.sdk
clang -target arm64-apple-ios15.0 -isysroot $SDK -dynamiclib -fobjc-arc -O2 \
      -install_name @executable_path/NewTermGlobeFix.dylib \
      -framework UIKit -framework Foundation -framework CoreGraphics \
      -framework CoreText -framework QuartzCore \
      -o src/NewTermGlobeFix.dylib src/NewTermGlobeFix.m
```

打包：解包原 deb → `patch_keyboard_globe.py` → 放入 dylib → `ldid -S` →
`inject_dylib.py NewTerm @executable_path/NewTermGlobeFix.dylib` →
`ldid -S<entitlements> NewTerm` → 改 `Info.plist` 与 `DEBIAN/control` 版本 →
`dpkg-deb --root-owner-group -Zxz -b`，产物命名 `NewTerm3_<版本>_arm64e.deb`。

## 六、验证与回滚

```bash
# 常量已改
xxd -s 0xd16b4 -l 4 Applications/NewTerm.app/NewTerm     # 08008052
# 弱链接已注入
strings Applications/NewTerm.app/NewTerm | grep NewTermGlobeFix
```

实测要点：随便跑一条长中文输出（例如插件状态报告），正文左右两侧应各留下约 8pt 的干净空白，
每行右侧完整；重点是换行处**不再丢字**（3.0.6 那种 `DynamicLibrarie` 直接接 `没有` 的现象应消失）。
字距会比原生紧约 4%，这是为了在不改列数（不改 pty、不重排）的前提下腾出两侧空白。可用 `stty size` 复核：第二项应为 60（列），第一项是行数。

出问题回滚：装回官方 `ws.hbang.newterm33_3.0~beta1-2048_iphoneos-arm64e.deb` 覆盖即可，
或装回上一版 `ws.hbang.newterm33_3.0.3_iphoneos-arm64e.deb`（已在 `archive/`）。
