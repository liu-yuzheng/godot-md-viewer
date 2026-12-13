@tool
extends EditorPlugin
## Markdown 阅读器插件入口
##
## 形态：**主屏插件**，但把顶部那个主屏按钮隐藏掉。
##
## 为什么必须是主屏插件：只有注册成主屏，Godot 才会在切换主屏（双击 .gd / .tscn、
## 点 2D / 3D）时调用 _make_visible() 帮我们让位。之前试过「不注册主屏、自己
## 把其它主屏 set_visible(false)」的写法，结果是编辑器内部「当前主屏」状态没变，
## 双击 .gd 时 Godot 认为还停在脚本页、不会重新显示，脚本编辑器就永远被盖住
## ——表现就是「其它文件打不开了」。所以这里老老实实走主屏机制。
##
## 用起来仍是「打开 .md 就在编辑区显示」：按钮隐藏后顶部看不到 Markdown 标签，
## 双击 .md 自动切过来，点 2D / 3D / 脚本自动让位。

const MdEditor = preload("ui/md_editor.gd")
const MdDocScript = preload("core/md_doc.gd")

const PLUGIN_NAME := "Markdown"

## 插件认的 Markdown 扩展名（与 md_loader.gd 保持一致）
const MD_EXTS := ["md", "markdown", "mdown"]
## 启动时清理纯文本标签的扫描上限，避免超大工程卡启动
const MD_SCAN_LIMIT := 400

## 候选图标，按顺序取第一个编辑器主题里存在的
const ICON_CANDIDATES := ["TextFile", "RichTextLabel", "Script", "File", "Help", "Node"]

var _panel: PanelContainer
var _editor: Control
var _loader: ResourceFormatLoader
## 被摘下来的主屏按钮（移出容器后不在树上，需要保留引用避免成为野节点）
var _hidden_button: Button


func _enter_tree() -> void:
	_editor = MdEditor.new()
	_editor.name = "MarkdownReader"
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor.close_requested.connect(_on_close_requested)

	_panel = PanelContainer.new()
	_panel.name = "MarkdownPreview"
	_panel.visible = false
	# 主屏容器是 VBoxContainer：只设 anchors 会被布局忽略，面板只能拿到最小高度，
	# 表现为正文被压成两行的细条。必须同时打开水平和竖直的 EXPAND。
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel.add_child(_editor)
	EditorInterface.get_editor_main_screen().add_child(_panel)

	_boot.call_deferred()


func _exit_tree() -> void:
	if is_instance_valid(_panel):
		if _panel.get_parent() != null:
			_panel.get_parent().remove_child(_panel)
		_panel.queue_free()
	_panel = null
	_editor = null
	_hidden_button = null

	if _loader != null:
		# 编辑器关闭时引擎可能已经先清理了自定义加载器，先确认还在再删，
		# 否则 remove_resource_format_loader 会抛 "i >= loader_count"
		if ResourceLoader.get_recognized_extensions_for_type("MdDoc").has("md"):
			ResourceLoader.remove_resource_format_loader(_loader)
		_loader = null


## 注册加载器不能太早：编辑器启动时「先扫文件系统、再注册全局脚本类」，
## 那一步会把 GDScript 重新加载一遍，早先注册的加载器实例会随之失效
## （表现为 .md 认不出来、双击退回系统默认程序）。所以等扫描稳定后再注册，
## 注册完主动再扫一次，让 .md 被归类成 MdDoc。
##
## 但「等扫描结束」只是一次时间猜测，撞上重载就永远装不上（不同工程、不同插件
## 组合下启动顺序不一样，实测同一个工程两次启动结果都可能不同）。所以现在改成
## 注册-校验-重试，直到引擎真的认下 .md 为止。
func _boot() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	var guard := 0
	while fs.is_scanning() and guard < 600:
		guard += 1
		await get_tree().process_frame

	await _ensure_loader()
	fs.scan()

	# 编辑器启动时会还原上次打开过的标签页。如果历史上某个 .md 被当成纯文本打开过，
	# 它会被还原成一个 TextEditor 标签，并先把 md 以 TextFile 载入资源缓存；
	# 之后哪怕加载器就位，双击也只会聚焦那个文本标签 —— 表现就是「怎么点都是纯文本」。
	# 关掉这些残留标签，缓存里的 TextFile 随之释放，md 才会重新认成 MdDoc。
	if _loader_ready():
		_reclaim_text_tabs()

	# 主屏按钮由编辑器在本插件激活后创建，等一帧再找它。
	# 但如果插件是「在已打开的编辑器里刚勾选启用」的，编辑器重建按钮栏的时机
	# 可能晚于这里，所以再多补几帧重试（幂等，找到过就不再动作）。
	await get_tree().process_frame
	_hide_main_screen_button()
	for i in range(8):
		if _hidden_button != null:
			break
		await get_tree().process_frame
		_hide_main_screen_button()

	if OS.get_cmdline_args().has("--md-selftest"):
		_selftest.call_deferred()

	# 启动竞态兜底：实测「还原标签页」有时会晚于插件初始化好几秒，那时它又会把
	# md 载成 TextFile。前 6 秒内每秒补一遍（同时确认加载器没被脚本重载弄丢）。
	for i in range(6):
		await get_tree().create_timer(1.0).timeout
		if not is_inside_tree():
			return
		if not _loader_ready():
			await _ensure_loader()
		if _loader_ready():
			_reclaim_text_tabs()


func _loader_ready() -> bool:
	return ResourceLoader.get_recognized_extensions_for_type("MdDoc").has("md")


## 反复尝试直到加载器真的生效（每次失败都重建实例，避免用失效的旧实例）
func _ensure_loader() -> void:
	for attempt in range(16):
		if _loader_ready():
			return
		_install_loader()
		for i in range(2):
			await get_tree().process_frame
	if not _loader_ready():
		push_warning("[Markdown Viewer] 资源加载器注册失败，.md 仍会被当作纯文本打开；请重启编辑器再试。")


func _install_loader() -> bool:
	if _loader_ready():
		return true
	_loader = load("res://addons/md_viewer/core/md_loader.gd").new()
	if _loader == null:
		return false
	ResourceLoader.add_resource_format_loader(_loader, true)
	return _loader_ready()


# ---------------------------------------------------------------------------
# 收拾被当成纯文本打开的 .md 标签
# ---------------------------------------------------------------------------

## 关掉资源缓存里「不是 MdDoc」的那些 md 标签页（典型情况是被当纯文本打开的 TextFile）。
## 只在缓存里已经有、且类型不对时动手，正常情况什么都不做。
func _reclaim_text_tabs() -> void:
	var se := EditorInterface.get_script_editor()
	if se == null:
		return
	for path in _collect_md_paths():
		if not ResourceLoader.has_cached(path):
			continue
		var res = ResourceLoader.load(path)
		# TextFile 不是 GDScript 能直接引用的类名，这里按「脚本是不是 md_doc.gd」判断
		var script: Script = res.get_script() if res != null else null
		if script == null or script.resource_path != MdDocScript.resource_path:
			se.close_file(path)


func _collect_md_paths() -> PackedStringArray:
	var out := PackedStringArray()
	var fs := EditorInterface.get_resource_filesystem()
	if fs == null:
		return out
	var root := fs.get_filesystem()
	if root == null:
		return out
	_collect_md_dir(root, out)
	return out


func _collect_md_dir(dir: EditorFileSystemDirectory, out: PackedStringArray) -> void:
	if out.size() >= MD_SCAN_LIMIT:
		return
	for i in range(dir.get_file_count()):
		var file_name := str(dir.get_file(i))
		if file_name.get_extension().to_lower() in MD_EXTS:
			out.append(dir.get_path().path_join(file_name))
		if out.size() >= MD_SCAN_LIMIT:
			return
	for i in range(dir.get_subdir_count()):
		_collect_md_dir(dir.get_subdir(i), out)
		if out.size() >= MD_SCAN_LIMIT:
			return


# ---------------------------------------------------------------------------
# 隐藏主屏按钮（保留主屏机制，只是不显示这个入口）
# ---------------------------------------------------------------------------

## 主屏插件的按钮是 EditorNode 按 _get_plugin_name() 生成的，没有 API 能关掉。
## 这里定位到顶部那排主屏按钮（2D / 3D / 脚本 / 游戏 / 资源商店）所在容器，
## 把属于本插件的按钮摘下来。
##
## 注意不能用 visible = false：编辑器切主屏时会跳过不可见的按钮，
## 导致 set_main_screen_editor("Markdown") 静默失效（表现为双击 .md 没反应）。
## 移出容器则不占位、不可见，同时 set_pressed() 仍然正常触发主屏切换。
##
## 找不到也没关系：功能不受影响，只是顶部会多一个 Markdown 按钮。
func _hide_main_screen_button() -> void:
	var bar := _main_screen_bar()
	if bar == null:
		return
	var targets: Array = []
	for child in bar.get_children():
		if child is Button and str((child as Button).text) == PLUGIN_NAME:
			targets.append(child)
	for target in targets:
		bar.remove_child(target)
		_hidden_button = target as Button
		break


## 顶部主屏按钮所在的容器：借「2D」按钮反查它的父节点
func _main_screen_bar() -> Node:
	var base := EditorInterface.get_base_control()
	if base == null:
		return null
	for node in base.find_children("*", "Button", true, false):
		if not (node is Button):
			continue
		# 2D / 3D 按钮文字不随界面语言变化，拿来反查按钮栏最稳
		if str((node as Button).text) == "2D" or str((node as Button).text) == "3D":
			return node.get_parent()
	return null


# ---------------------------------------------------------------------------
# 主屏插件接口
# ---------------------------------------------------------------------------

func _has_main_screen() -> bool:
	return true


func _get_plugin_name() -> String:
	return PLUGIN_NAME


func _get_plugin_icon() -> Texture2D:
	var theme := EditorInterface.get_editor_theme()
	if theme != null:
		for name in ICON_CANDIDATES:
			if theme.has_icon(name, "EditorIcons"):
				return theme.get_icon(name, "EditorIcons")
	return null


## 交给 Godot 管理显示与隐藏：切到 2D / 3D / 脚本页时它会调 false，
## 这样其它编辑器（尤其是脚本页）不会被预览挡住。
func _make_visible(visible: bool) -> void:
	if not is_instance_valid(_panel):
		return
	# 编辑器如果重建过顶部按钮栏，借每次切换再摘一次（幂等：已经摘掉时找不到就什么都不做）
	if visible:
		_hide_main_screen_button()
	# 切走时先把编辑中的内容落盘，避免「切到脚本页看代码」把改动丢掉
	if not visible and _editor != null and _editor.has_method("flush_save"):
		_editor.call("flush_save")
	_panel.visible = visible


# ---------------------------------------------------------------------------
# 自定义资源编辑器分派
# ---------------------------------------------------------------------------

func _handles(object: Object) -> bool:
	if object == null or not (object is Resource):
		return false
	var script := object.get_script()
	return script != null and script.resource_path == MdDocScript.resource_path


func _edit(object: Object) -> void:
	if _editor == null or object == null:
		return
	_editor.open_doc(object)
	EditorInterface.set_main_screen_editor(PLUGIN_NAME)
	_ensure_visible.call_deferred()


## 启动瞬间「隐藏主屏按钮」和「切主屏」可能落在同一帧，导致切换没生效。
## 下一帧确认一次，没切过去就再切一次（幂等，正常情况什么都不会做）。
func _ensure_visible() -> void:
	await get_tree().process_frame
	if not is_instance_valid(_panel) or _panel.visible:
		return
	EditorInterface.set_main_screen_editor(PLUGIN_NAME)


## 阅读器里点「✕」或按 Esc：回到脚本编辑器
func _on_close_requested() -> void:
	EditorInterface.set_main_screen_editor("Script")


# ---------------------------------------------------------------------------
# 临时自检（仅在命令行带 --md-selftest 时执行）
# ---------------------------------------------------------------------------

func _selftest() -> void:
	var fs := EditorInterface.get_resource_filesystem()
	var guard := 0
	while fs.is_scanning() and guard < 600:
		guard += 1
		await get_tree().process_frame

	print("[t] icon=", _get_plugin_icon())
	print("[t] loader_ok=", ResourceLoader.get_recognized_extensions_for_type("MdDoc").has("md"))
	print("[t] 主屏按钮已摘除=", _hidden_button != null,
		" 在树中=", _hidden_button.is_inside_tree() if _hidden_button != null else "-")

	var doc = ResourceLoader.load("res://docs/demo.md")
	print("[t] loaded=", doc)
	if doc == null:
		print("[t] FAIL 加载失败")
		return

	_edit(doc)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 打开后 visible=", _panel.visible, " panel_size=", _panel.size)
	print("[t] anchors=", (_editor.get("_anchors") as Array).size())
	print("[t] outline=", (_editor.get("_outline_items") as Array).size())
	print("[t] 正文区=", (_editor.get("_scroll") as Control).size,
		" 大纲=", (_editor.get("_outline_panel") as Control).size)
	print("[t] 缩放=", _editor.get("_zoom"), " 字号集合=", _probe_font_sizes(_editor.get("_doc_host")))

	# 关键回归验证：切到脚本页 / 3D 时预览必须让位，否则「其它文件打不开」
	EditorInterface.set_main_screen_editor("Script")
	await get_tree().process_frame
	print("[t] 切到脚本页后 visible=", _panel.visible,
		" 脚本编辑器可见=", _script_editor_visible())

	EditorInterface.set_main_screen_editor("3D")
	await get_tree().process_frame
	print("[t] 切到 3D 后 visible=", _panel.visible)

	# 再打开一次 .md，应当能切回预览并铺满
	_edit(doc)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 再次打开 visible=", _panel.visible, " panel_size=", _panel.size)

	# 内部链接：demo.md 里指向 ../README.md
	_editor.call("_on_link", "../README.md")
	await get_tree().process_frame
	print("[t] 点站内链接后 current=", _editor.get("_current"))
	print("[t] history=", _editor.get("_history"), " pos=", _editor.get("_hist_pos"))

	_editor.call("_go_back")
	await get_tree().process_frame
	print("[t] 后退后 current=", _editor.get("_current"))

	_editor.call("_go_forward")
	await get_tree().process_frame
	print("[t] 前进后 current=", _editor.get("_current"))

	_editor.call("_jump_to", 3)
	print("[t] 大纲跳转无报错")

	_editor.call("_on_link", "https://godotengine.org")
	print("[t] 外链调用无报错（headless 下不实际拉起浏览器）")

	# ---- 阅读模式：大纲跳转精度（标题必须顶到视口上方，而不是「刚好露出来」）----
	_editor.call("open_path", "res://docs/demo.md", true)
	await get_tree().process_frame
	await get_tree().process_frame
	_editor.call("_jump_to", 5)
	await get_tree().process_frame
	await get_tree().process_frame
	var scroll2 = _editor.get("_scroll")
	var anchor5 = (_editor.get("_anchors") as Array)[5]
	var gap: float = (anchor5["node"] as Control).get_global_rect().position.y - (scroll2 as Control).get_global_rect().position.y
	print("[t] 大纲跳转: 目标标题离顶部=", snappedf(gap, 0.1),
		" active=", _editor.get("_active_index"), "（期望 active=5，间距≈8）")
	print("[t] 跳转后高亮项=", _editor.get("_outline_tree").get_selected().get_text(0))

	# ---- 阅读 ⇄ 编辑 的位置一致性（同一个位置，不是跳回文档开头）----
	var read_x: float = (anchor5["node"] as Control).get_global_rect().position.x
	_editor.call("_set_editing", true)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var code_pos = _editor.get("_code")
	var lines_at = _editor.get("_outline_lines")
	var expect_line: int = int(lines_at[5]) if lines_at.size() > 5 else -1
	var code_x: float = (code_pos as Control).get_global_rect().position.x + (code_pos as TextEdit).get_total_gutter_width()
	print("[t] 切进编辑: 期望行=", expect_line, " 光标行=", (code_pos as TextEdit).get_caret_line(),
		" 首行可见=", (code_pos as TextEdit).get_first_visible_line())
	print("[t] 文字起点 x: 阅读=", snappedf(read_x, 0.1), " 编辑=", snappedf(code_x, 0.1),
		" 偏差=", snappedf(code_x - read_x, 0.1))
	print("[t] 左边距=", _editor.get("_edit_host").get_theme_constant("margin_left"),
		" 行号槽宽=", (code_pos as TextEdit).get_total_gutter_width())

	_editor.call("_set_editing", false)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 切回阅读: active=", _editor.get("_active_index"), "（应仍为 5）")

	# ---- 编辑模式 ----
	var tmp := "res://docs/_md_selftest_tmp.md"
	var w := FileAccess.open(tmp, FileAccess.WRITE)
	w.store_string("# 标题一\n\n- 项目 A\n- 项目 B\n\n## 标题二\n\n正文一段。\n")
	w.close()

	_editor.call("open_path", tmp, true)
	await get_tree().process_frame
	_editor.call("_set_editing", true)
	await get_tree().process_frame
	await get_tree().process_frame

	var code = _editor.get("_code")
	print("[t] 编辑模式 editing=", _editor.get("_editing"),
		" code_lines=", code.get_line_count(),
		" 行号=", code.gutters_draw_line_numbers,
		" 当前行高亮=", code.highlight_current_line,
		" 编辑器可见=", (_editor.get("_edit_host") as Control).visible,
		" 阅读区可见=", (scroll2 as Control).visible)
	print("[t] 编辑模式大纲行号=", _editor.get("_outline_lines"))

	# 语法着色：标题行、列表行、正文行都要有颜色
	var hi = _editor.get("_highlighter")
	print("[t] 着色 h1=", _first_color(hi.get_line_syntax_highlighting(0)),
		" list=", _first_color(hi.get_line_syntax_highlighting(2)),
		" h2=", _first_color(hi.get_line_syntax_highlighting(5)),
		" 正文=", _first_color(hi.get_line_syntax_highlighting(7)))

	# 列表自动续行：在第 2 行（- 项目 A）末尾回车
	code.set_caret_line(2, false, true, -1)
	code.set_caret_column(code.get_line(2).length(), false)
	code.insert_text_at_caret("\n")
	await get_tree().process_frame
	print("[t] 回车续列表 第3行=", "[", code.get_line(3), "]")

	# 编辑模式点大纲：光标应落到对应源码行
	var items = _editor.get("_outline_items")
	var lines = _editor.get("_outline_lines")
	_editor.get("_outline_tree").set_selected(items[lines.size() - 1], 0)
	await get_tree().process_frame
	print("[t] 点大纲末项 → 光标行=", code.get_caret_line(), "（期望 ", lines[lines.size() - 1], "）")

	# 自动保存：Ctrl+S 等价路径
	_editor.call("_flush_save")
	await get_tree().process_frame
	var disk := _read_text(tmp)
	print("[t] 落盘 行数=", disk.count("\n"), " 含续行标记=", disk.contains("- 项目 B\n- "),
		" dirty=", _editor.get("_dirty"))
	print("[t] 改动已写回磁盘:", disk.begins_with("# 标题一"))

	# 自动保存：不手动 flush，等计时器自己触发
	code.insert_text_at_caret("自动保存验证")
	print("[t] 编辑后 dirty=", _editor.get("_dirty"), " meta=", _editor.get("_meta_label").text)
	await get_tree().create_timer(1.2).timeout
	var disk2 := _read_text(tmp)
	print("[t] 自动保存生效=", disk2.contains("自动保存验证"),
		" dirty=", _editor.get("_dirty"),
		" meta=", _editor.get("_meta_label").text)
	print("[t] 编辑器字号=", code.get_theme_font_size("font_size"), " 缩放=", _editor.get("_zoom"))
	print("[t] 标题行区块=", hi.get_line_syntax_highlighting(0))

	# 快捷键路由：焦点在 CodeEdit 里时 Ctrl+E / Ctrl+S 是否真的送达插件
	code.grab_focus()
	await get_tree().process_frame
	_send_key(KEY_E, true)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] Ctrl+E 后 editing=", _editor.get("_editing"), "（起始为编辑中，此处应为 false）")
	_send_key(KEY_E, true)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 再按 Ctrl+E 后 editing=", _editor.get("_editing"), "（应为 true）")

	# Ctrl+S 立即保存
	code.set_line(0, "# 标题一 改过了")
	await get_tree().process_frame
	await get_tree().process_frame
	_send_key(KEY_S, true)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] Ctrl+S 后 磁盘含改动=", _read_text(tmp).contains("改过了"),
		" dirty=", _editor.get("_dirty"))

	# 退回阅读视图
	_editor.call("_set_editing", false)
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 退回阅读 editing=", _editor.get("_editing"),
		" 阅读区可见=", (scroll2 as Control).visible,
		" 编辑区可见=", (_editor.get("_edit_host") as Control).visible,
		" anchors=", (_editor.get("_anchors") as Array).size())

	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp + ".uid"))

	# ✕ 关闭预览应当回到脚本编辑器
	_editor.call("_on_close_pressed")
	await get_tree().process_frame
	await get_tree().process_frame
	print("[t] 关闭后 visible=", _panel.visible,
		" 脚本编辑器可见=", _script_editor_visible())


func _script_editor_visible() -> bool:
	var se := EditorInterface.get_script_editor()
	if se == null:
		return false
	return se.is_visible_in_tree()


func _probe_font_sizes(root) -> Array:
	var out: Array = []
	if root != null:
		_collect_font_sizes(root, out)
	out.sort()
	return out


func _collect_font_sizes(node: Node, out: Array) -> void:
	if node is RichTextLabel:
		var size := (node as RichTextLabel).get_theme_font_size("normal_font_size")
		if size > 0 and not out.has(size):
			out.append(size)
	for child in node.get_children():
		_collect_font_sizes(child, out)


func _first_color(info: Dictionary) -> String:
	if info.is_empty():
		return "-"
	var keys := info.keys()
	keys.sort()
	return str((info[keys[0]] as Dictionary).get("color"))


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var t := f.get_as_text()
	f.close()
	return t


func _send_key(keycode: Key, ctrl: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.ctrl_pressed = ctrl
	ev.pressed = true
	Input.parse_input_event(ev)
