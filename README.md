# Godot Markdown Viewer

在 Godot 4 编辑器里直接读、写 Markdown。**双击文件系统里的任意 `.md`，文档就铺满主编辑区**——和双击 `.gd` 跳到脚本页是同一个手感，不用切外部软件，不占侧边栏，也不多出一个顶部标签。

照着 Obsidian 的组织方式来：正文 + 右侧大纲 + 前进/后退，并且**能就地改**——按 `Ctrl + E` 切到源码编辑，停手自动保存。

本 README 就是插件渲染出来的，你在这里看到的排版，就是它支持的全部能力。

[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Godot](https://img.shields.io/badge/Godot-4.2%2B-478cbf.svg)](https://godotengine.org)
[![Version](https://img.shields.io/badge/version-1.0.0-brightgreen.svg)](https://github.com/liu-yuzheng/godot-md-viewer/releases)
[![Stars](https://img.shields.io/github/stars/liu-yuzheng/godot-md-viewer.svg)](https://github.com/liu-yuzheng/godot-md-viewer/stargazers)

![阅读视图：在文件系统里双击 .md，正文铺满主编辑区，右侧自动生成大纲](docs/assets/reading.png)

*阅读视图：双击任意 `.md`，正文铺满主编辑区，右侧是按标题自动生成的大纲。*

## 为什么需要它

写 Godot 项目的文档、笔记、设计草案，绕不开 Markdown。但工程里的 `.md` 在编辑器里双击只会跳进内置的纯文本视图：没有标题层级，没有表格，图片是一行路径字符串，更别说站内跳转。

这个插件补的就是这一段：把 `.md` 注册成一种资源，让它像 `.tscn`、`.gd` 一样有专属的编辑界面。全在编辑器内部完成，不切窗口、不开新标签、不引入第三方 Markdown 库。

## 特性

- **双击即开**：`.md` 被注册成一种资源，双击自动切到 Markdown 主屏并渲染，滚动位置按文件记忆
- **大纲导航**：右侧自动生成标题树，点击把标题滚到视口顶部；正文滚动时当前章节自动高亮
- **就地编辑**：`Ctrl + E` 切到源码模式（行号、当前行高亮、Markdown 语法着色），再按一次切回阅读
- **自动保存**：停手 0.8 秒写盘，`Ctrl + S` 立即保存；切文件、切主屏、按 `✕` 都会先落盘
- **链接可点**：站内 `.md` 链接就地跳转并压入历史栈，`#标题` 跳到对应章节，`http(s)` 交给系统浏览器
- **后退 / 前进**：`Alt + ←` / `Alt + →`，像浏览器一样回看
- **自动刷新**：外部编辑器保存后 1 秒内重新渲染，滚动位置不丢
- **原生控件渲染**：正文 `RichTextLabel`（可框选复制）、表格 `GridContainer`、图片 `TextureRect`
- **跟随编辑器主题**：亮色 / 暗色自动适配，颜色全部取自编辑器主题，没有硬编码死色值
- **零依赖**：纯 GDScript，不引入任何第三方库，也不影响导出的游戏包

## 环境要求

- **Godot 4.2 及以上**，纯编辑器插件（`@tool` + 主屏插件），不参与运行时
- 已在 **Godot 4.7.stable** 上实测：资源识别、双击分派、主屏让位（切到脚本页 / 3D 后 `.gd` `.tscn` 正常打开）、大纲跳转、内部链接、历史栈全部通过

## 安装

1. 把整个 `addons/md_viewer/` 目录复制到你的工程 `res://addons/` 下
2. 打开 **项目 → 项目设置 → 插件**（Project → Project Settings → Plugins）
3. 找到 `Markdown Viewer`，把状态切换成 **启用**

也可以从 GitHub 下载 ZIP（Code → Download ZIP）后只取 `addons/md_viewer/` 那一层。

启用后顶部不会多出按钮：插件会把自己那个主屏按钮摘掉，只保留「双击 `.md` 就打开」这一个入口，不占工具栏。如果你是**在编辑器已经打开的情况下**才去勾选启用的，那次会话里按钮可能还会留在顶栏，重启编辑器后就没了。

如果希望团队里所有人克隆下来就自动启用，写进 `project.godot` 即可：

```ini
[editor_plugins]

enabled=PackedStringArray("res://addons/md_viewer/plugin.cfg")
```

## 使用

### 阅读

在左下 **文件系统** 面板里双击任意 `.md`（扩展名 `md` / `markdown` / `mdown`），内容直接铺满整个主编辑区。点顶部 **2D / 3D / 脚本** 或双击 `.gd` `.tscn`，预览立刻让位给对应编辑器；再双击 `.md` 又回到预览，滚动位置还在原处。

也可以点工具栏的 **打开…** 在项目里挑文件。想回到代码：点工具栏最右边的 **✕**，或按 `Esc`。

### 编辑

点工具栏的 **编辑**（或 `Ctrl + E`），整篇变成可编辑源码，右侧大纲同步变成「点一下把光标送到那行」。

![编辑模式：行号、当前行高亮，标题与列表各自着色](docs/assets/editing.png)

*编辑模式（`Ctrl + E`）：行号、当前行高亮、Markdown 语法着色，右上角同时能切回「阅读」。*

源码模式下：

- 行号、当前行高亮、Markdown 语法着色（标题 / 强调 / 行内代码 / 代码块 / 链接各自上色）
- 列表项末尾回车自动续 `- ` / `1. `（有序列表编号自增），空列表项上再回车就结束列表
- `Tab` 缩进 2 个空格；选中多行按 `Tab` 整体缩进
- 编辑中不再轮询磁盘，避免自己刚写的字被「外部改动」覆盖

切换时**停在原处**：阅读到哪一节，切进编辑光标就落在那一节的标题行并贴在顶部；编辑时停在哪一行，切回阅读就跳到该行所属的章节。两侧留白共用一套数值，行号槽的宽度从留白里扣掉，所以文字起点不会左右跳。

再点一次 **阅读**（或 `Ctrl + E`）回到渲染视图。

### 快捷键

| 操作 | 快捷键 |
| :--- | :--- |
| 后退 / 前进 | `Alt + ←` / `Alt + →` |
| 放大 / 缩小字号 | `Ctrl + =` / `Ctrl + -`，或 `Ctrl + 滚轮`，或工具栏 `A− / A+` |
| 字号恢复默认 | `Ctrl + 0` |
| 编辑 / 阅读 切换 | `Ctrl + E`（或工具栏「编辑 / 阅读」） |
| 立即保存 | `Ctrl + S` |
| 显示 / 隐藏大纲 | `Ctrl + Shift + O` |
| 关闭预览、回到脚本页 | `Esc` 或工具栏 `✕`（编辑中先按 `Esc` 退回阅读，再按一次才关闭） |
| 重新渲染当前文件 | 点工具栏的「刷新」按钮 |

快捷键只在预览显示时生效，不会和编辑器自己的键位（比如 `F5` 运行项目）打架；`Ctrl + 滚轮` 也只在鼠标位于预览区内时才被接管。

字号缩放会记住，下次打开编辑器还是你调好的比例；源码模式沿用同一倍率。正文里 `Ctrl+C` 复制、`Ctrl+A` 全选都是正常的文本控件行为。

## 语法支持

| 语法 | 是否支持 | 备注 |
| :--- | :---: | :--- |
| ATX 标题 `#` 至 `######` | 支持 | 1–3 级用强调色，4–6 级用正文字色 |
| Setext 标题 `===` / `---` | 支持 | 单行段落下方紧跟分隔符时识别 |
| 粗体 / 斜体 / 删除线 | 支持 | `**b**`、`*i*`、`~~s~~`、`***bi***` |
| 行内代码 | 支持 | 用编辑器等宽字体渲染 |
| 围栏代码块 | 支持 | 带语言标记时显示角标，反引号和 `~~~` 都行 |
| 引用块 | 支持 | 左侧强调色竖线，支持多层嵌套 |
| 有序 / 无序列表 | 支持 | 按缩进识别层级，支持续行 |
| 任务列表 | 支持 | `- [ ]` / `- [x]` 显示为 ☐ / ☑ |
| 分割线 | 支持 | `---`、`***`、`___` |
| GFM 表格 | 支持 | 支持左 / 中 / 右对齐 |
| 图片 | 支持 | 本地相对路径、`res://`、`http(s)` 远程图 |
| 自动链接 | 支持 | `https://example.com` 尖括号包裹 |
| 站内链接 / 锚点 | 支持 | `[文案](../README.md)`、`[文案](#章节标题)` |
| 脚注 / 公式 / HTML 块 | 不支持 | 会当作普通文本显示 |

想验一遍全部语法，去 `docs/demo.md`——那里把各个语法都堆了一遍。

## 已知限制

这几条是设计上主动做的取舍，不是 bug：

1. **不是完整的 Markdown 编辑器**：就地编辑只给到「源码 + 行号 + 语法着色」这层，没有实时预览分屏、图片粘贴上传、表格可视化编辑。重排版仍建议交给惯用编辑器，保存后这边 1 秒内自动刷新
2. **单窗口 + 历史栈，不做多标签**：Obsidian 的多标签靠 `Ctrl + 点击` 新开，这里用 `Alt + ←/→` 回退代替，同时只显示一个文档
3. **会给 `.md` 生成 `.uid` 伴生文件**：因为 `.md` 被注册成了资源类型，Godot 会像对待脚本那样为每个 md 写一个 `xxx.md.uid`。这是引擎行为，建议和 `.gd.uid` 一样一起提交版本库
4. **段落中间的图片**会降级成 `🖼 alt` 文字，只有独占一行的图片才真正显示——`RichTextLabel` 的行内图片没有可靠的等比缩放写法
5. **表格不横向滚动**，列太宽时靠单元格内换行
6. **不解析 HTML**：`<div>`、`<br>`、`<img>` 之类会原样显示成文本
7. **图片格式**只支持 `png` / `jpg` / `webp` 以及已被 Godot 导入的纹理；`svg` 走 `ResourceLoader` 能显示，走文件直读不行

## 常见问题

**双击 `.md` 没反应，还是打开成纯文本？**
两种情况，都跟 Godot 对 `.md` 的默认处理有关：

1. **插件没启用**。去 项目设置 → 插件 确认 `Markdown Viewer` 是勾上的，然后**重启编辑器**（在已经打开的编辑器里勾选启用，主屏和文件类型往往不会立刻生效）。
2. **这个 `.md` 以前被当纯文本打开过**。Godot 会把上次打开的标签页记进 `.godot/editor/script_editor_cache.cfg`，下次启动先原样还原——还原时 md 就以 `TextFile` 进了资源缓存，于是双击只会聚焦那个文本标签，永远轮不到插件。插件启动后会把这类标签自动关掉（前 6 秒内反复确认），关掉的同时缓存里的 `TextFile` 也一起释放，随后 md 就重新认成 `MdDoc`。如果还残留，手动关掉那个文本标签页再双击即可。

顺带一提：Godot 内置的 `TextFile` 也声称认识 `.md`，所以插件的 `ResourceFormatLoader` 必须抢在它前面注册。编辑器启动过程会重载一次 GDScript，让刚注册的加载器实例失效，插件为此做了「注册-校验-重试」，同一个工程不同次启动的时序差异也能覆盖。

**切到 2D / 3D / 脚本页之后，双击 `.gd` 打不开？**
这是早期版本最严重的一个 bug，已修复。原因见下面的「实现说明」。如果你遇到，说明用的是旧版本。

**改完插件代码没生效？**
编辑器插件脚本不会热重载，改完要**重启编辑器**。

**会不会打进导出的游戏里？**
不会。插件只在编辑器里加载，运行时完全不参与。

**字号太大了 / 太小了？**
`Ctrl + 滚轮` 或 `Ctrl + =` / `Ctrl + -` 调，`Ctrl + 0` 复位。缩放比例会记住。

## 实现说明

给要改代码的人，几条踩过的坑：

**必须是主屏插件，不能是「自己隐藏别人的」旁路方案。** 只有注册成主屏，Godot 才会在切到 2D / 3D / 脚本页时帮我们隐藏预览。早先试过「不注册主屏、自己在 `_make_visible` 里把别的主屏 `set_visible(false)`」，结果编辑器内部「当前主屏」状态没跟着变，双击 `.gd` 时引擎认为还停在脚本页、不重新显示，脚本编辑器就永远被盖住——表现就是「其它文件打不开」。现在走正规主屏机制，只是把那个按钮从顶部栏摘掉。

**摘按钮不能用 `visible = false`。** 隐藏了按钮，`EditorInterface.set_main_screen_editor("Markdown")` 就会静默失效（连双击都切不过去）。正确做法是 `bar.remove_child(button)`，并且保存引用防止节点被野指针回收。

**加载器不能在 `_enter_tree` 里立即注册。** 那时 `update_scripts_classes` 会重载 GDScript，让实例失效，之后报 `No loader found`。要等 `EditorFileSystem.is_scanning()` 结束再注册。

**BBCode 只转义 `[` → `[lb]`。** Godot 的 `RichTextLabel` 不做 HTML 实体解码，把 `&` `<` `>` 转成实体会原样显示成 `&amp;`。

**主屏容器是 `VBoxContainer`，子控件必须 `SIZE_EXPAND_FILL`。** 只设 anchors 的话面板只拿到最小高度，正文区正好两行——就是「文本下方一大片空位」的根因。

**大纲跳转要等一帧。** `_render()` 刚 `add_child` 的控件同帧 `global_rect` 全是 0，直接算偏移会跳错位置。

## 目录结构

```
addons/md_viewer/
├── plugin.cfg                  插件元信息
├── plugin.gd                   注册加载器、主屏插件接口、.md 分派
├── core/
│   ├── md_parser.gd            Markdown → 块列表 + 行内 BBCode
│   ├── md_renderer.gd          块列表 → 控件树（并记录标题锚点）
│   ├── md_doc.gd               .md 的资源表示（只存路径）
│   └── md_loader.gd            ResourceFormatLoader：让引擎认识 md
└── ui/
    ├── md_editor.gd            主编辑区阅读 / 编辑器（正文 / 大纲 / 历史栈）
    └── md_highlighter.gd       源码模式的 Markdown 语法着色
```

分了三层，改起来方便：想渲染到游戏里，只替换 `md_renderer.gd`；想换界面布局，只动 `md_editor.gd`；解析逻辑 `md_parser.gd` 完全不依赖编辑器 API。

## 二次开发

- 改配色：`md_renderer.gd` 顶部的 `MUTED_HEX`、`ACCENT_FALLBACK` 两个常量
- 改字号比例：同一文件里的 `HEADING_RATIOS`（h1–h6 相对正文的倍率）；正文字号跟随编辑器主题字号，用 `Ctrl + 滚轮` 微调
- 改大纲宽度：`md_editor.gd` 里的 `OUTLINE_WIDTH`（默认 200）
- 改自动保存延迟：`md_editor.gd` 里的 `SAVE_DELAY`（默认 0.8 秒）
- 改源码模式配色：`md_highlighter.gd` 的 `setup()`，按主题明暗自动取色
- 加语法（比如脚注）：在 `md_parser.gd` 里加新的 `Block` 类型，再在 `md_renderer.gd` 的 `add_block` 里加一个分支
- 改完插件脚本要**重启编辑器**才生效

参考 Godot 官方文档：[编辑器插件](https://docs.godotengine.org/zh-cn/4.x/tutorials/plugins/editor/index.html)

## 参与贡献

欢迎 issue 和 PR。提之前请花一点时间：

- **报 bug**：带上 Godot 版本（`帮助 → 关于`）、复现步骤、输出面板里相关的报错，有截图更好
- **提 PR**：功能改动先开 issue 聊一下方向，避免写完发现理念不合
- **代码风格**：缩进用 tab；GDScript 里涉及 Variant 的 `:=` 一律改成显式类型标注（否则 `Cannot infer the type` 编译不过）；`core/` 层不要直接碰 `EditorInterface`，编辑器相关的统一从 `plugin.gd` 或 `md_editor.gd` 传进来，这样渲染层将来才能搬进游戏
- **自检**：改完先跑一遍无头编辑器，确保 0 error

```bash
godot --headless --editor --quit
```

## 许可证

[MIT](LICENSE)。可商用、可闭源、可改，保留版权声明即可。

## English

A Markdown viewer and editor for the Godot 4 editor. Double-click any `.md` in the FileSystem dock and it opens full-size in the main editing area, with an outline panel, back/forward history, clickable internal links, and in-place source editing (`Ctrl + E`) with autosave.

Pure GDScript, editor-only, no runtime dependencies, does not affect exported games. Requires Godot 4.2 or newer. Install by copying `addons/md_viewer/` into your project and enabling it in Project → Project Settings → Plugins. Licensed under MIT.
