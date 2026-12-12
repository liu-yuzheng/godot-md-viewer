@tool
extends VBoxContainer
## 主编辑区里的 Markdown 阅读器（参考 Obsidian 的阅读视图）
##
## 由 EditorPlugin 在本插件处理 .md 资源时显示，铺满主编辑区——也就是平时
## 脚本编辑器所在的位置，而不是侧边另开一个 Dock 标签。
##
## 交互：
##   - 左侧正文：滚动、框选复制、点击链接
##   - 右侧大纲：点击跳到对应标题；正文滚动时自动高亮当前章节
##   - 工具栏：后退 / 前进（Alt+← / Alt+→）、刷新、大纲开关
##   - 站内 .md 链接就地跳转并压入历史栈，滚动位置按文件记忆
##   - 外部编辑器保存后 1 秒内自动重渲染

## 用户要求关闭预览（退回脚本编辑器）
signal close_requested

const MdParser = preload("../core/md_parser.gd")
const MdRenderer = preload("../core/md_renderer.gd")
const MdHighlighter = preload("md_highlighter.gd")

const OUTLINE_WIDTH := 200
const POLL_INTERVAL := 1.0
const MUTED_COLOR := Color(0.545, 0.545, 0.545)
const ACCENT_FALLBACK := Color(0.36, 0.62, 0.98)
const ACTIVE_LINE := 30.0

## 正文左右留白。阅读视图和源码编辑视图共用这一套，切换时光标位置才不会跳。
## 编辑视图里 CodeEdit 会自己画行号槽，所以要把它从留白里扣掉。
const PAGE_MARGIN_H := 24
const PAGE_MARGIN_TOP := 16
const PAGE_MARGIN_BOTTOM := 48
## 跳转标题时标题离视口顶部的留白（和 Obsidian 一样顶到上方，而不是贴着下沿）
const HEADING_PAD := 8.0
## 停止输入多久后自动保存（秒）
const SAVE_DELAY := 0.8

## 字号缩放：默认略大于编辑器字号，可 Ctrl+= / Ctrl+- / Ctrl+滚轮 调整
const ZOOM_MIN := 0.7
const ZOOM_MAX := 2.4
const ZOOM_STEP := 0.1
const ZOOM_DEFAULT := 1.1
const ZOOM_SETTING := "md_viewer/zoom"

var _open_btn: Button
var _back_btn: Button
var _forward_btn: Button
var _path_label: Label
var _meta_label: Label
var _refresh_btn: Button
var _outline_btn: Button
var _zoom_out_btn: Button
var _zoom_in_btn: Button
var _zoom_label: Label
var _close_btn: Button
var _edit_btn: Button
var _scroll: ScrollContainer
var _doc_host: VBoxContainer
var _edit_host: Control
var _code: CodeEdit
var _highlighter: SyntaxHighlighter
var _save_timer: Timer
var _outline_panel: PanelContainer
var _outline_tree: Tree
var _http: HTTPRequest
var _timer: Timer
var _dialog: EditorFileDialog

## 大纲项与标题控件一一对应
var _anchors: Array = []
var _outline_items: Array = []
## 当前高亮的章节下标，用来切断「选中 → 跳转 → 再选中」的回环
var _active_index := -1

## 打开过的文件路径，用于后退 / 前进
var _history: Array = []
var _hist_pos := -1
var _current := ""
var _current_mtime := 0
var _scroll_memo: Dictionary = {}

## 编辑模式状态
var _editing := false
var _dirty := false
var _loading_code := false
## 从编辑切回阅读时，要跳到的标题下标（渲染完成后消费掉）
var _pending_anchor := -1
var _auto_inserting := false
var _last_line_count := 1
## 编辑模式下大纲项对应的源码行号（与 _outline_items 一一对应）
var _outline_lines: Array = []
## 编辑模式下大纲的结构签名，用来判断「标题有没有真的变」，没变就不重建树
var _outline_sig := ""
## 每个文件上次的光标行
var _caret_memo: Dictionary = {}
## 滚动同步是否已排队：滚动信号是在容器重排前发出的，要推迟到布局结束再算
var _sync_queued := false
## 编辑模式下扫描标题 / 列表用的正则
var _re_atx: RegEx
var _re_setext_eq: RegEx
var _re_setext_dash: RegEx
var _re_list: RegEx

## 防止「大纲选中」与「正文滚动」互相触发形成回环
var _syncing := false

## 当前缩放倍率（1.0 = 编辑器默认字号）
var _zoom := ZOOM_DEFAULT

var _busy := false
var _job: Dictionary = {}
var _queue: Array = []


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	_load_zoom()
	_build_regexes()
	_build_toolbar()
	_build_body()
	_build_http()
	_build_timer()
	_build_save_timer()
	_show_hint("在左侧「文件系统」里双击 .md，或点上方「打开…」选一个文件")
	_update_zoom_label()
	_update_nav()


# ---------------------------------------------------------------------------
# 界面搭建
# ---------------------------------------------------------------------------

func _build_toolbar() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	add_child(margin)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 4)
	margin.add_child(bar)

	_back_btn = _tool_button("←", "后退（Alt+←）")
	_back_btn.pressed.connect(_go_back)
	bar.add_child(_back_btn)

	_forward_btn = _tool_button("→", "前进（Alt+→）")
	_forward_btn.pressed.connect(_go_forward)
	bar.add_child(_forward_btn)

	_open_btn = _tool_button("打开…", "在项目里挑一个 Markdown 文件")
	_open_btn.pressed.connect(_on_open_pressed)
	bar.add_child(_open_btn)

	_edit_btn = _tool_button("编辑", "编辑源码（Ctrl+E）")
	_edit_btn.pressed.connect(_toggle_editing)
	bar.add_child(_edit_btn)

	_path_label = Label.new()
	_path_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_path_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(_path_label)

	_meta_label = Label.new()
	_meta_label.add_theme_color_override("font_color", MUTED_COLOR)
	_meta_label.add_theme_font_size_override("font_size", 11)
	_meta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(_meta_label)

	_zoom_out_btn = _tool_button("A−", "缩小字号（Ctrl+-）")
	_zoom_out_btn.pressed.connect(_zoom_out)
	bar.add_child(_zoom_out_btn)

	_zoom_label = Label.new()
	_zoom_label.custom_minimum_size = Vector2(40, 0)
	_zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_zoom_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_zoom_label.add_theme_color_override("font_color", MUTED_COLOR)
	_zoom_label.add_theme_font_size_override("font_size", 11)
	_zoom_label.tooltip_text = "字号缩放（Ctrl+滚轮，Ctrl+0 恢复默认）"
	bar.add_child(_zoom_label)

	_zoom_in_btn = _tool_button("A+", "放大字号（Ctrl+=）")
	_zoom_in_btn.pressed.connect(_zoom_in)
	bar.add_child(_zoom_in_btn)

	_outline_btn = _tool_button("大纲", "显示 / 隐藏大纲（Ctrl+Shift+O）")
	_outline_btn.toggle_mode = true
	_outline_btn.button_pressed = true
	_outline_btn.toggled.connect(_set_outline_visible)
	bar.add_child(_outline_btn)

	_refresh_btn = _tool_button("刷新", "重新读取并渲染当前文件")
	_refresh_btn.pressed.connect(_reload_current)
	bar.add_child(_refresh_btn)

	_close_btn = _tool_button("✕", "关闭预览，回到脚本编辑器（Esc）")
	_close_btn.pressed.connect(_on_close_pressed)
	bar.add_child(_close_btn)

	add_child(HSeparator.new())


func _build_body() -> void:
	var body := HBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	add_child(body)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(_scroll)

	var page := MarginContainer.new()
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("margin_left", PAGE_MARGIN_H)
	page.add_theme_constant_override("margin_right", PAGE_MARGIN_H)
	page.add_theme_constant_override("margin_top", PAGE_MARGIN_TOP)
	page.add_theme_constant_override("margin_bottom", PAGE_MARGIN_BOTTOM)
	_scroll.add_child(page)

	_doc_host = VBoxContainer.new()
	_doc_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_doc_host.add_theme_constant_override("separation", 6)
	page.add_child(_doc_host)

	# 编辑视图：和正文滚动区互斥显示，切换时容器自动让它铺满
	# 用普通 Control 而不是 MarginContainer：行号槽比左右留白宽时要往里「倒挂」，
	# 而 MarginContainer 的边距只能是非负数，抵消不掉那点差值。
	_edit_host = Control.new()
	_edit_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_edit_host.visible = false
	body.add_child(_edit_host)

	_code = CodeEdit.new()
	_code.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_code.gutters_draw_line_numbers = true
	_code.gutters_line_numbers_min_digits = 3
	_code.highlight_current_line = true
	_code.highlight_all_occurrences = false
	_code.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_code.indent_size = 2
	_code.indent_use_spaces = true
	_code.indent_automatic = false
	_code.code_completion_enabled = false
	_code.auto_brace_completion_enabled = false
	_code.minimap_draw = false
	_code.scroll_smooth = true
	_highlighter = MdHighlighter.new()
	_highlighter.setup(EditorInterface.get_editor_theme())
	_code.syntax_highlighter = _highlighter
	_code.text_changed.connect(_on_code_changed)
	_code.caret_changed.connect(_sync_outline_to_caret)
	_edit_host.add_child(_code)

	_outline_panel = PanelContainer.new()
	_outline_panel.custom_minimum_size = Vector2(OUTLINE_WIDTH, 0)
	body.add_child(_outline_panel)

	var outline_box := VBoxContainer.new()
	outline_box.add_theme_constant_override("separation", 2)
	_outline_panel.add_child(outline_box)

	var head_margin := MarginContainer.new()
	head_margin.add_theme_constant_override("margin_left", 10)
	head_margin.add_theme_constant_override("margin_top", 8)
	head_margin.add_theme_constant_override("margin_bottom", 2)
	outline_box.add_child(head_margin)

	var head := Label.new()
	head.text = "大纲"
	head.add_theme_color_override("font_color", MUTED_COLOR)
	head.add_theme_font_size_override("font_size", 11)
	head_margin.add_child(head)

	_outline_tree = Tree.new()
	_outline_tree.hide_root = true
	_outline_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_outline_tree.item_selected.connect(_on_outline_pick)
	outline_box.add_child(_outline_tree)

	_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll_changed)


func _build_http() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 12.0
	_http.request_completed.connect(_on_http_completed)
	add_child(_http)


func _build_timer() -> void:
	_timer = Timer.new()
	_timer.wait_time = POLL_INTERVAL
	_timer.autostart = true
	_timer.timeout.connect(_poll_file)
	add_child(_timer)


func _tool_button(text: String, tip: String) -> Button:
	var button := Button.new()
	button.text = text
	button.tooltip_text = tip
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	return button


## 只在预览可见时接管键盘，别的界面（脚本页、3D 视图）完全不受影响。
## 不用按钮 Shortcut 是为了避免和编辑器自带键位（比如 F5 运行项目）抢。
func _shortcut_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return

	if key.keycode == KEY_ESCAPE and not key.ctrl_pressed and not key.alt_pressed and not key.shift_pressed:
		if _editing:
			_set_editing(false)
		else:
			_on_close_pressed()
		accept_event()
		return

	if key.alt_pressed and not key.ctrl_pressed and not key.shift_pressed:
		if key.keycode == KEY_LEFT:
			_go_back()
			accept_event()
		elif key.keycode == KEY_RIGHT:
			_go_forward()
			accept_event()
	elif key.ctrl_pressed and key.shift_pressed and key.keycode == KEY_O:
		_outline_btn.button_pressed = not _outline_btn.button_pressed
		accept_event()
	elif key.ctrl_pressed and not key.alt_pressed and not key.shift_pressed:
		if key.keycode == KEY_EQUAL or key.keycode == KEY_KP_ADD:
			_zoom_in()
			accept_event()
		elif key.keycode == KEY_MINUS or key.keycode == KEY_KP_SUBTRACT:
			_zoom_out()
			accept_event()
		elif key.keycode == KEY_0 or key.keycode == KEY_KP_0:
			_set_zoom(ZOOM_DEFAULT)
			accept_event()
		elif key.keycode == KEY_E:
			_set_editing(not _editing)
			accept_event()
		elif key.keycode == KEY_S:
			_flush_save()
			accept_event()


## Ctrl + 滚轮缩放（_input 早于 GUI 处理，能在滚动区吃掉之前拦下）
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if not (event is InputEventMouseButton):
		return
	var button := event as InputEventMouseButton
	if not button.pressed or not button.ctrl_pressed:
		return
	# 只在鼠标落在阅读器范围内时接管，避免影响编辑器其它面板的 Ctrl+滚轮
	if not get_global_rect().has_point(get_global_mouse_position()):
		return
	if button.button_index == MOUSE_BUTTON_WHEEL_UP:
		_zoom_in()
		get_viewport().set_input_as_handled()
	elif button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_zoom_out()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# 字号缩放
# ---------------------------------------------------------------------------

func _load_zoom() -> void:
	var settings := EditorInterface.get_editor_settings()
	if settings != null and settings.has_setting(ZOOM_SETTING):
		_zoom = clampf(float(settings.get_setting(ZOOM_SETTING)), ZOOM_MIN, ZOOM_MAX)
	else:
		_zoom = ZOOM_DEFAULT


func _save_zoom() -> void:
	var settings := EditorInterface.get_editor_settings()
	if settings != null:
		settings.set_setting(ZOOM_SETTING, _zoom)


func _zoom_in() -> void:
	_set_zoom(_zoom + ZOOM_STEP)


func _zoom_out() -> void:
	_set_zoom(_zoom - ZOOM_STEP)


func _set_zoom(value: float) -> void:
	var next := clampf(snappedf(value, 0.05), ZOOM_MIN, ZOOM_MAX)
	if is_equal_approx(next, _zoom):
		return
	_zoom = next
	_save_zoom()
	_update_zoom_label()
	if not _current.is_empty():
		_apply_code_font()
		if not _editing:
			_render(true)


func _on_close_pressed() -> void:
	_flush_save()
	close_requested.emit()


func _update_zoom_label() -> void:
	if _zoom_label != null:
		_zoom_label.text = "%d%%" % int(round(_zoom * 100.0))


# ---------------------------------------------------------------------------
# 对外入口
# ---------------------------------------------------------------------------

## 由 EditorPlugin._edit 调用
func open_doc(doc) -> void:
	if doc == null:
		return
	open_path(str(doc.get("path")), true)


func _on_open_pressed() -> void:
	if _dialog == null:
		_dialog = EditorFileDialog.new()
		_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
		_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_dialog.add_filter("*.md, *.markdown, *.mdown", "Markdown")
		_dialog.file_selected.connect(_on_file_picked)
		add_child(_dialog)
	if not _current.is_empty():
		_dialog.current_dir = _current.get_base_dir()
	_dialog.popup_centered_ratio(0.5)


func _on_file_picked(path: String) -> void:
	open_path(path, true)


func open_path(path: String, push_history := true) -> void:
	if path.is_empty():
		return
	if not FileAccess.file_exists(path):
		_show_hint("文件不存在：%s" % path)
		return

	if path == _current:
		_reload_current()
		return

	if push_history:
		_stash_scroll()
		if _hist_pos < _history.size() - 1:
			_history = _history.slice(0, _hist_pos + 1)
		_history.append(path)
		_hist_pos = _history.size() - 1
	_load_file(path)
	_update_nav()


func _load_file(path: String) -> void:
	_flush_save()
	_current = path
	_current_mtime = FileAccess.get_modified_time(path)
	_caret_memo.erase(path)
	if _editing:
		_load_code()
		_build_outline_from_source()
		_update_meta()
	else:
		_render(false)


func _reload_current() -> void:
	if _current.is_empty():
		return
	_flush_save()
	_current_mtime = FileAccess.get_modified_time(_current)
	if _editing:
		_caret_memo[_current] = _code.get_caret_line()
		_load_code()
		_build_outline_from_source()
		_update_meta()
	else:
		_render(true)


func _go_back() -> void:
	if _hist_pos <= 0:
		return
	_stash_scroll()
	_hist_pos -= 1
	_load_file(str(_history[_hist_pos]))
	_update_nav()


func _go_forward() -> void:
	if _hist_pos >= _history.size() - 1:
		return
	_stash_scroll()
	_hist_pos += 1
	_load_file(str(_history[_hist_pos]))
	_update_nav()


# ---------------------------------------------------------------------------
# 渲染
# ---------------------------------------------------------------------------

func _render(keep_scroll: bool, anchor := -1) -> void:
	if _editing:
		return
	if _current.is_empty():
		_show_hint("在左侧「文件系统」里双击 .md，或点上方「打开…」选一个文件")
		return

	var text := _read_text(_current)
	var target_scroll := 0
	if keep_scroll:
		target_scroll = _scroll.scroll_vertical
	else:
		target_scroll = int(_scroll_memo.get(_current, 0))

	var blocks: Array = MdParser.parse(text)

	_clear_doc()
	var renderer = MdRenderer.new(EditorInterface.get_editor_theme(), _make_context())
	var doc_root = renderer.build(blocks)
	_doc_host.add_child(doc_root)

	_anchors = renderer.heading_anchors
	_build_outline()
	_update_header(text)
	if anchor >= 0:
		# 新控件这一帧还没布局，此刻读 global_rect 全是 0，直接跳会算错偏移。
		# 等一帧布局完成再跳，和 Obsidian 切回阅读时停在原处一致。
		_jump_to_after_layout.call_deferred(anchor)
	else:
		_apply_scroll.call_deferred(target_scroll)
	_pending_anchor = -1


func _apply_scroll(target: int) -> void:
	_scroll.scroll_vertical = target
	_queue_outline_sync()


func _make_context() -> Dictionary:
	var code_font = null
	var settings := EditorInterface.get_editor_settings()
	if settings != null:
		code_font = settings.get_setting("interface/editor/code_font")
	return {
		"base_dir": _current.get_base_dir(),
		"on_link": Callable(self, "_on_link"),
		"on_image_request": Callable(self, "_on_image"),
		"code_font": code_font,
		"scale": _zoom,
	}


func _clear_doc() -> void:
	for child in _doc_host.get_children():
		_doc_host.remove_child(child)
		child.queue_free()
	_anchors.clear()
	_outline_items.clear()
	_outline_tree.clear()
	_active_index = -1


func _show_hint(message: String) -> void:
	_clear_doc()
	_current = ""
	_dirty = false
	_editing = false
	if _edit_host != null:
		_edit_host.visible = false
	if _scroll != null:
		_scroll.visible = true
	if _edit_btn != null:
		_edit_btn.text = "编辑"
	_path_label.text = ""
	_path_label.tooltip_text = ""
	_meta_label.text = ""
	var wrap := MarginContainer.new()
	wrap.add_theme_constant_override("margin_top", 40)
	var label := Label.new()
	label.text = message
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_color_override("font_color", MUTED_COLOR)
	wrap.add_child(label)
	_doc_host.add_child(wrap)


func _update_header(text: String) -> void:
	_path_label.text = _current
	_path_label.tooltip_text = _current
	var line_count := 0
	if not text.is_empty():
		line_count = text.count("\n") + 1
	_meta_label.text = "%d 行 · %d 个标题" % [line_count, _anchors.size()]


func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text()
	file.close()
	return text


# ---------------------------------------------------------------------------
# 大纲
# ---------------------------------------------------------------------------

func _build_outline() -> void:
	_outline_lines.clear()
	_fill_outline(_anchors)


## entries 每项需要 level / text；下标与 _anchors（或编辑模式下的行号表）一一对应
func _fill_outline(entries: Array) -> void:
	_outline_items.clear()
	_outline_tree.clear()
	if entries.is_empty():
		return

	var root := _outline_tree.create_item()
	var stack: Array = []
	var accent := _accent_color()

	for i in entries.size():
		var anchor: Dictionary = entries[i]
		var level: int = int(anchor.get("level", 1))
		while not stack.is_empty() and int((stack[stack.size() - 1] as Dictionary).get("level", 1)) >= level:
			stack.pop_back()

		var parent_item: TreeItem = root
		if not stack.is_empty():
			parent_item = (stack[stack.size() - 1] as Dictionary).get("item")

		var item := _outline_tree.create_item(parent_item)
		item.set_text(0, str(anchor.get("text", "")))
		item.set_metadata(0, i)
		item.set_tooltip_text(0, str(anchor.get("text", "")))
		if level <= 2:
			item.set_custom_color(0, accent)

		stack.append({"level": level, "item": item})
		_outline_items.append(item)


func _accent_color() -> Color:
	var theme := EditorInterface.get_editor_theme()
	if theme != null and theme.has_color("accent_color", "Editor"):
		return theme.get_color("accent_color", "Editor")
	return ACCENT_FALLBACK


func _on_outline_pick() -> void:
	if _syncing:
		return
	var item := _outline_tree.get_selected()
	if item == null:
		return
	var index := int(item.get_metadata(0))
	if _editing:
		_goto_source_line(index)
	else:
		_jump_to(index)


func _jump_to(index: int) -> void:
	if index < 0 or index >= _anchors.size():
		return
	var node = (_anchors[index] as Dictionary).get("node")
	if not is_instance_valid(node):
		return
	_active_index = index
	_scroll_to_control(node)


## 等布局结束后再跳。_render 里刚 add_child 的控件这一帧坐标还不可信。
func _jump_to_after_layout(index: int) -> void:
	await get_tree().process_frame
	_jump_to(index)


## 把目标控件滚到视口顶部（留 HEADING_PAD 的呼吸位）。
##
## 不能用 ScrollContainer.ensure_control_visible()：那个只保证「刚好露出来」，
## 标题会停在视口最下沿，看起来像没跳过去。这里自己算偏移量，和 Obsidian 一致。
func _scroll_to_control(node: Control) -> void:
	var delta := node.get_global_rect().position.y - _scroll.get_global_rect().position.y - HEADING_PAD
	var bar := _scroll.get_v_scroll_bar()
	var limit := int(maxf(0.0, bar.max_value - bar.page))
	var target := int(round(float(_scroll.scroll_vertical) + delta))
	_scroll.scroll_vertical = clampi(target, 0, limit)
	_queue_outline_sync()


func _on_scroll_changed(_value: float) -> void:
	_queue_outline_sync()


## 滚动信号是在容器重排之前发出的，此刻读到的控件坐标还是旧的，直接同步会把
## 「当前章节」算错（表现为高亮条永远停在第 1 个标题）。所以推迟到布局结束再算。
func _queue_outline_sync() -> void:
	if _sync_queued:
		return
	_sync_queued = true
	_sync_outline_after_layout.call_deferred()


func _sync_outline_after_layout() -> void:
	_sync_queued = false
	if not _editing:
		_sync_outline_to_scroll()


func _sync_outline_to_scroll() -> void:
	if _syncing or _anchors.is_empty() or _outline_items.is_empty():
		return
	var view_top := _scroll.get_global_rect().position.y
	var best := -1
	for i in _anchors.size():
		var node = (_anchors[i] as Dictionary).get("node")
		if not is_instance_valid(node):
			continue
		if node.get_global_rect().position.y - view_top <= ACTIVE_LINE:
			best = i
		else:
			break
	if best < 0 or best >= _outline_items.size():
		return
	if best == _active_index:
		return
	_active_index = best
	_syncing = true
	_outline_tree.set_selected(_outline_items[best], 0)
	_outline_tree.scroll_to_item(_outline_items[best])
	_syncing = false


func _set_outline_visible(shown: bool) -> void:
	_outline_panel.visible = shown


# ---------------------------------------------------------------------------
# 链接
# ---------------------------------------------------------------------------

func _on_link(meta) -> void:
	var url := str(meta).strip_edges()
	if url.is_empty():
		return

	if url.begins_with("#"):
		_jump_to_heading(url.substr(1))
		return

	if url.begins_with("http://") or url.begins_with("https://") or url.begins_with("mailto:"):
		OS.shell_open(url)
		return

	var target := url
	if not target.begins_with("res://") and not target.is_absolute_path() and not target.contains(":/"):
		target = _current.get_base_dir().path_join(target).simplify_path()

	if _is_md(target) and FileAccess.file_exists(target):
		open_path(target, true)
	elif FileAccess.file_exists(target):
		OS.shell_open(ProjectSettings.globalize_path(target))
	else:
		_meta_label.text = "打不开：%s" % url


func _jump_to_heading(title: String) -> void:
	var wanted := title.strip_edges().to_lower()
	if wanted.is_empty():
		return
	for i in _anchors.size():
		if str((_anchors[i] as Dictionary).get("text", "")).to_lower() == wanted:
			_jump_to(i)
			if i < _outline_items.size():
				_syncing = true
				_outline_tree.set_selected(_outline_items[i], 0)
				_syncing = false
			return


func _is_md(path: String) -> bool:
	return ["md", "markdown", "mdown"].has(path.get_extension().to_lower())


# ---------------------------------------------------------------------------
# 远程图片
# ---------------------------------------------------------------------------

func _on_image(node: TextureRect, url: String, placeholder: Label) -> void:
	_queue.append({"node": node, "url": url, "ph": placeholder})
	_pump()


func _pump() -> void:
	if _busy or _http == null or _queue.is_empty():
		return
	var job: Dictionary = _queue.pop_front()
	if _http.request(str(job["url"])) != OK:
		_finish_job(job, null)
		_pump()
		return
	_job = job
	_busy = true


func _on_http_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_busy = false
	var job := _job
	_job = {}
	var texture: Texture2D = null

	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
		var image := Image.new()
		var err := image.load_png_from_buffer(body)
		if err != OK:
			err = image.load_jpg_from_buffer(body)
		if err != OK:
			err = image.load_webp_from_buffer(body)
		if err == OK:
			texture = ImageTexture.create_from_image(image)

	_finish_job(job, texture)
	_pump()


func _finish_job(job: Dictionary, texture: Texture2D) -> void:
	var node = job.get("node")
	var placeholder = job.get("ph")
	if is_instance_valid(node):
		if texture != null:
			node.custom_minimum_size = Vector2(0, 0)
			node.texture = texture
		elif is_instance_valid(placeholder):
			placeholder.text = "图片下载失败：%s" % str(job.get("url"))
	if is_instance_valid(placeholder) and texture != null:
		placeholder.queue_free()


# ---------------------------------------------------------------------------
# 自动刷新与滚动记忆
# ---------------------------------------------------------------------------

func _poll_file() -> void:
	if _editing:
		return
	if not is_visible_in_tree() or _current.is_empty():
		return
	if not FileAccess.file_exists(_current):
		return
	var mtime := FileAccess.get_modified_time(_current)
	if mtime > 0 and mtime != _current_mtime:
		_reload_current()


func _stash_scroll() -> void:
	if not _current.is_empty():
		_scroll_memo[_current] = _scroll.scroll_vertical


func _update_nav() -> void:
	_back_btn.disabled = _hist_pos <= 0
	_forward_btn.disabled = _hist_pos >= _history.size() - 1


# ---------------------------------------------------------------------------
# 编辑模式（源码编辑 + 自动保存）
# ---------------------------------------------------------------------------

## 编辑模式下扫标题 / 列表用的正则（RegEx 不是常量，只能在运行期建）
func _build_regexes() -> void:
	_re_atx = RegEx.create_from_string("^ {0,3}(#{1,6})\\s+(.*)$")
	_re_setext_eq = RegEx.create_from_string("^ {0,3}=+\\s*$")
	_re_setext_dash = RegEx.create_from_string("^ {0,3}-{2,}\\s*$")
	_re_list = RegEx.create_from_string("^(\\s*)([-*+]|\\d{1,9}[.)])(\\s+|$)")


func _build_save_timer() -> void:
	_save_timer = Timer.new()
	_save_timer.wait_time = SAVE_DELAY
	_save_timer.one_shot = true
	_save_timer.timeout.connect(_flush_save)
	add_child(_save_timer)


func _toggle_editing() -> void:
	_set_editing(not _editing)


## 阅读视图 ↔ 源码编辑。切换时容器会自动把当前可见的那个铺满正文区。
func _set_editing(on: bool) -> void:
	if _editing == on:
		return
	if _current.is_empty():
		# 还没打开文档：直接让用户挑一个
		_on_open_pressed()
		return

	if on:
		# 记下阅读时正看着的章节，切进编辑后要停在同一个地方，而不是弹回文档开头
		var anchor := _visible_anchor_index()
		_editing = true
		_scroll.visible = false
		_edit_host.visible = true
		_edit_btn.text = "阅读"
		_edit_btn.tooltip_text = "切回阅读视图（Ctrl+E）"
		_load_code()
		_build_outline_from_source()
		_align_edit_host.call_deferred()
		_focus_source_at_anchor(anchor)
		_update_meta()
		_code.grab_focus()
	else:
		_flush_save()
		_caret_memo[_current] = _code.get_caret_line()
		# 把「正在编辑的那一行」换算成阅读视图里的标题下标，切回去停在原处
		_pending_anchor = _anchor_for_source_line(_code.get_first_visible_line())
		_editing = false
		_edit_host.visible = false
		_scroll.visible = true
		_edit_btn.text = "编辑"
		_edit_btn.tooltip_text = "编辑源码（Ctrl+E）"
		_render(false, _pending_anchor)
		_update_meta()


## 把磁盘内容读进编辑器。光标回到上次离开这个文件时的行。
func _load_code() -> void:
	_loading_code = true
	_code.text = _read_text(_current)
	_dirty = false
	_last_line_count = _code.get_line_count()
	_apply_code_font()
	var line := clampi(int(_caret_memo.get(_current, 0)), 0, maxi(0, _code.get_line_count() - 1))
	_code.set_caret_line(line, false, true, -1)
	_code.set_caret_column(0, false)
	_loading_code = false
	_highlighter.clear_highlighting_cache()
	_code.center_viewport_to_caret()


## 让源码编辑区和阅读区文字起点落在同一处：留白扣掉 CodeEdit 自己画的行号槽宽度。
## 行号槽宽度要等控件真正完成一次布局才准，所以调用方一般用 call_deferred。
func _align_edit_host() -> void:
	if _edit_host == null or _code == null:
		return
	# 文字起点 = 偏移 + 行号槽宽，要让这个和值和阅读区的左右留白完全相等
	var gutter := _code.get_total_gutter_width()
	_code.offset_left = PAGE_MARGIN_H - gutter
	_code.offset_right = -PAGE_MARGIN_H
	_code.offset_top = PAGE_MARGIN_TOP
	_code.offset_bottom = 0


## 阅读视图里当前贴在最上面的标题下标（找不到返回 -1）
func _visible_anchor_index() -> int:
	var view_top := _scroll.get_global_rect().position.y
	var best := -1
	for i in _anchors.size():
		var node = (_anchors[i] as Dictionary).get("node")
		if not is_instance_valid(node):
			continue
		if (node as Control).get_global_rect().position.y - view_top <= ACTIVE_LINE:
			best = i
		else:
			break
	return best


## 切进编辑模式：把光标放到该标题对应的源码行，并让这一行贴着顶部
func _focus_source_at_anchor(index: int) -> void:
	if index < 0 or index >= _outline_lines.size():
		return
	var line := int(_outline_lines[index])
	_code.set_caret_line(line, false, true, -1)
	_code.set_caret_column(0, false)
	_code.set_line_as_first_visible(line, 0)


## 源码行 → 阅读视图里的标题下标（取该行之前最近的一个标题）
func _anchor_for_source_line(line: int) -> int:
	var best := -1
	for i in _outline_lines.size():
		if int(_outline_lines[i]) <= line:
			best = i
		else:
			break
	return best


## 编辑器用等宽字体，字号跟随「编辑器主题字号 × 缩放倍率」
func _apply_code_font() -> void:
	if _code == null:
		return
	var settings := EditorInterface.get_editor_settings()
	if settings != null:
		var font = settings.get_setting("interface/editor/code_font")
		if font is Font:
			_code.add_theme_font_override("font", font)
	var base := 16
	var theme := EditorInterface.get_editor_theme()
	if theme != null:
		var themed := theme.get_font_size("font_size", "Label")
		if themed > 0:
			base = themed
	_code.add_theme_font_size_override("font_size", maxi(9, int(round(float(base) * _zoom))))


func _on_code_changed() -> void:
	if _loading_code:
		return

	var count := _code.get_line_count()
	var grew := count > _last_line_count
	_last_line_count = count

	_dirty = true
	_highlighter.clear_highlighting_cache()
	_save_timer.start()
	if _meta_label != null:
		_meta_label.text = "未保存…"

	if grew:
		_maybe_continue_list()
	_rebuild_outline_from_code.call_deferred()


## 回车后自动续列表标记，像 Obsidian 那样。空列表项上再回车则结束列表。
func _maybe_continue_list() -> void:
	if _auto_inserting:
		return
	var line := _code.get_caret_line()
	if line <= 0 or _code.get_caret_column() != 0:
		return

	var prev := _code.get_line(line - 1)
	var m := _re_list.search(prev)
	if m == null:
		return

	var lead := prev.substr(0, m.get_start(2))
	var marker := m.get_string(2)
	var spaces := m.get_string(3)

	if prev.substr(m.get_end()).strip_edges().is_empty():
		# 空项再回车 = 结束列表：去掉标记，只留缩进
		_rewrite_line(line - 1, lead, line)
		return

	var next_marker := marker
	var last := marker.substr(marker.length() - 1)
	if last == "." or last == ")":
		next_marker = str(int(marker.substr(0, marker.length() - 1)) + 1) + last

	var text := lead + next_marker + spaces
	var current := _code.get_line(line)
	_rewrite_line(line, text + current, line)


func _rewrite_line(target_line: int, text: String, caret_line: int) -> void:
	_auto_inserting = true
	_code.set_line(target_line, text)
	_code.set_caret_line(caret_line, false, true, -1)
	_code.set_caret_column(text.length() if caret_line == target_line else 0, false)
	_auto_inserting = false


## 写盘。停手 SAVE_DELAY 秒后自动触发，Ctrl+S 立即触发，切文件 / 切主屏也会先落盘。
func _flush_save() -> void:
	if _save_timer != null and not _save_timer.is_stopped():
		_save_timer.stop()
	if not _dirty or _current.is_empty() or _code == null:
		return

	var file := FileAccess.open(_current, FileAccess.WRITE)
	if file == null:
		if _meta_label != null:
			_meta_label.text = "保存失败：%s" % error_string(FileAccess.get_open_error())
		return
	file.store_string(_code.text)
	file.close()

	_dirty = false
	_current_mtime = FileAccess.get_modified_time(_current)
	# 告诉编辑器这个文件在磁盘上变了，否则它会以为内容还是加载时的旧版
	var fs := EditorInterface.get_resource_filesystem()
	if fs != null:
		fs.update_file(_current)
	_update_meta()


## 给插件用的公开入口：切走主屏时把没保存的内容落盘
func flush_save() -> void:
	_flush_save()


func _update_meta() -> void:
	if _current.is_empty():
		return
	if _editing:
		_path_label.text = _current
		_path_label.tooltip_text = _current
		var tail := " · 未保存" if _dirty else ""
		_meta_label.text = "%d 行 · %d 个标题%s" % [_code.get_line_count(), _outline_lines.size(), tail]
	else:
		_update_header(_read_text(_current))


func _rebuild_outline_from_code() -> void:
	if not _editing:
		return
	# 每敲一个字都重建树会让大纲滚动位置反复弹回顶部，所以先比对结构签名
	if _source_outline_data().get("sig", "") == _outline_sig:
		return
	_build_outline_from_source()
	_sync_outline_to_caret()


## 编辑模式下的大纲直接扫源码行，这样点大纲能把光标送到那一行
func _build_outline_from_source() -> void:
	var data := _source_outline_data()
	_outline_lines = data.get("lines", [])
	_outline_sig = str(data.get("sig", ""))
	_active_index = -1
	_fill_outline(data.get("entries", []))


## 扫一遍源码，抽出标题数据 + 结构签名。同时支持 ATX 标题和 Setext 下划线式标题。
func _source_outline_data() -> Dictionary:
	var entries: Array = []
	var lines: Array = []
	var parts: PackedStringArray = []
	var count := _code.get_line_count()
	var in_fence := false
	for i in count:
		var line := _code.get_line(i)
		# 围栏代码块里的 # 不是标题，跳过，否则大纲会和阅读视图对不上
		if line.strip_edges().begins_with("```") or line.strip_edges().begins_with("~~~"):
			in_fence = not in_fence
			continue
		if in_fence:
			continue
		var m := _re_atx.search(line)
		if m != null:
			var level := m.get_string(1).length()
			var text := m.get_string(2).strip_edges()
			entries.append({"level": level, "text": text})
			lines.append(i)
			parts.append("%d:%d:%s" % [i, level, text])
			continue
		if line.strip_edges().is_empty() or i + 1 >= count:
			continue
		var under := _code.get_line(i + 1)
		var setext := 0
		if _re_setext_eq.search(under) != null:
			setext = 1
		elif _re_setext_dash.search(under) != null:
			setext = 2
		if setext > 0:
			var stext := line.strip_edges()
			entries.append({"level": setext, "text": stext})
			lines.append(i)
			parts.append("%d:%d:%s" % [i, setext, stext])
	return {"entries": entries, "lines": lines, "sig": "|".join(parts)}


func _goto_source_line(index: int) -> void:
	if index < 0 or index >= _outline_lines.size():
		return
	_active_index = index
	_code.set_caret_line(int(_outline_lines[index]), false, true, -1)
	_code.set_caret_column(0, false)
	_code.center_viewport_to_caret()
	_code.grab_focus()


## 光标移动时高亮所属章节（只改选中项，不回调跳转，避免回环）
func _sync_outline_to_caret() -> void:
	if _syncing or not _editing:
		return
	if _outline_lines.is_empty() or _outline_items.is_empty():
		return

	var caret := _code.get_caret_line()
	var best := 0
	for i in _outline_lines.size():
		if int(_outline_lines[i]) <= caret:
			best = i
		else:
			break
	if best >= _outline_items.size() or best == _active_index:
		return

	_active_index = best
	_syncing = true
	_outline_tree.set_selected(_outline_items[best], 0)
	_outline_tree.scroll_to_item(_outline_items[best])
	_syncing = false
