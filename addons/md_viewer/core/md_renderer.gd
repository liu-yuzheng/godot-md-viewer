extends RefCounted
## Markdown 渲染器（Godot 4.x 编辑器）
##
## 用 RichTextLabel / GridContainer / TextureRect 等原生控件拼出文档，
## 好处是：能选中复制、表格是真表格、图片按宽度自适应、链接可点击，
## 而且完全跟随编辑器的亮/暗主题。
##
## 用法：
##   var r := MdRenderer.new(theme, {"base_dir": "res://docs", "on_link": callable})
##   panel.add_child(r.build(MdParser.parse(text)))

const MdParser = preload("md_parser.gd")

## 标题相对正文字号的倍率（h1..h6）
const HEADING_RATIOS := [1.9, 1.6, 1.38, 1.2, 1.08, 1.0]
## 取不到编辑器主题字号时的兜底正文字号
const FALLBACK_BODY_SIZE := 16
const MUTED_HEX := "#8b8b8b"
const MUTED_COLOR := Color(0.545, 0.545, 0.545)
const ACCENT_FALLBACK := Color(0.36, 0.62, 0.98)


var _theme: Theme
var _accent: Color
var _font_color: Color
var _code_font: Font
var _base_dir: String
var _on_link: Callable
var _on_image_request: Callable
var _quote_depth := 0

## 正文字号 = 编辑器主题字号 × 用户缩放倍率，所有字号与间距都由它推导
var _scale := 1.0
var _base_size := FALLBACK_BODY_SIZE
var _body_size := FALLBACK_BODY_SIZE
var _code_size := FALLBACK_BODY_SIZE - 1
var _cell_size := FALLBACK_BODY_SIZE - 1

## 渲染过程中记录每个标题的控件，供阅读器生成大纲、点击跳转
## 每项：{"level": int, "text": String, "node": Control}
var heading_anchors: Array = []


func _init(editor_theme: Theme, context: Dictionary) -> void:
	_theme = editor_theme
	_accent = _pick_color(["accent_color"], "Editor", ACCENT_FALLBACK)
	_font_color = _pick_color(["font_color"], "Label", Color(0.82, 0.82, 0.82))
	_code_font = _resolve_code_font(context.get("code_font", null))
	_base_dir = str(context.get("base_dir", ""))
	_on_link = context.get("on_link", Callable())
	_on_image_request = context.get("on_image_request", Callable())
	_base_size = _resolve_base_size()
	_scale = clampf(float(context.get("scale", 1.0)), 0.6, 3.0)
	_apply_scale()


# ---------------------------------------------------------------------------
# 尺寸换算
# ---------------------------------------------------------------------------

## 正文字号跟随编辑器主题，这样高 DPI / 界面缩放下也不会偏小
func _resolve_base_size() -> int:
	if _theme != null:
		var themed := _theme.get_font_size("font_size", "Label")
		if themed > 0:
			return themed
	var fallback := ThemeDB.fallback_font_size
	if fallback > 0:
		return fallback
	return FALLBACK_BODY_SIZE


func _apply_scale() -> void:
	_body_size = maxi(9, int(round(float(_base_size) * _scale)))
	_code_size = maxi(9, _body_size - 1)
	_cell_size = _code_size


## 间距也随缩放一起变，否则字放大了行距还挤着
func _px(value: float) -> int:
	return maxi(0, int(round(value * _scale)))


## 次要文字（语言标签、图片说明、占位提示）用比正文小一档
func _small_size() -> int:
	return maxi(9, _body_size - 3)


func _heading_size(level: int) -> int:
	var ratio: float = HEADING_RATIOS[clampi(level, 1, 6) - 1]
	return maxi(_body_size + 2, int(round(float(_body_size) * ratio)))


# ---------------------------------------------------------------------------
# 对外入口
# ---------------------------------------------------------------------------

func build(blocks: Array) -> VBoxContainer:
	heading_anchors.clear()
	var root := VBoxContainer.new()
	root.name = "MarkdownDocument"
	root.add_theme_constant_override("separation", _px(8.0))
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for block in blocks:
		add_block(root, block)
	return root


## block 是 MdParser.Block 实例（这里不写类型注解，避免跨脚本内部类引用）
func add_block(parent: Control, block) -> void:
	match block.type:
		"heading":
			_add_heading(parent, block)
		"paragraph":
			_add_paragraph(parent, block)
		"code":
			_add_code(parent, block)
		"quote":
			_add_quote(parent, block)
		"list":
			_add_list(parent, block)
		"table":
			_add_table(parent, block)
		"hr":
			_add_hr(parent)
		"image":
			_add_image(parent, block)


# ---------------------------------------------------------------------------
# 各类块
# ---------------------------------------------------------------------------

func _add_heading(parent: Control, block) -> void:
	var level: int = clampi(block.level, 1, 6)
	if block.text.strip_edges() == "":
		return
	var size: int = _heading_size(level)

	if parent.get_child_count() > 0:
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, _px(10.0 if level <= 2 else 5.0))
		parent.add_child(spacer)

	var body := MdParser.inline_bbcode(block.text)
	var bb := ""
	if level <= 3:
		bb = "[font_size=%d][b][color=#%s]%s[/color][/b][/font_size]" % [size, _accent.to_html(false), body]
	else:
		bb = "[font_size=%d][b]%s[/b][/font_size]" % [size, body]
	var title := _rtl(bb, size)
	parent.add_child(title)
	heading_anchors.append({"level": level, "text": block.text.strip_edges(), "node": title})

	if level == 1:
		var rule := ColorRect.new()
		rule.color = _tint(_accent, 0.45)
		rule.custom_minimum_size = Vector2(0, maxi(1, _px(2.0)))
		rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		parent.add_child(rule)


func _add_paragraph(parent: Control, block) -> void:
	if block.text.strip_edges() == "":
		return
	var bb := MdParser.inline_bbcode(block.text)
	if _quote_depth > 0:
		bb = "[color=%s]%s[/color]" % [MUTED_HEX, bb]
	parent.add_child(_rtl(bb, _body_size))


func _add_code(parent: Control, block) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = _tint(_font_color, 0.06)
	sb.border_width_left = 3
	sb.border_color = _tint(_accent, 0.7)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = _px(10.0)
	sb.content_margin_right = _px(10.0)
	sb.content_margin_top = _px(8.0)
	sb.content_margin_bottom = _px(8.0)
	panel.add_theme_stylebox_override("panel", sb)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", _px(2.0))
	panel.add_child(col)

	if block.lang != "":
		var tag := Label.new()
		tag.text = block.lang
		tag.add_theme_font_size_override("font_size", _small_size())
		tag.add_theme_color_override("font_color", MUTED_COLOR)
		col.add_child(tag)

	var text := MdParser.escape_bbcode(block.code)
	if text.strip_edges() == "":
		text = " "
	var rtl := _rtl(text, _code_size)
	if _code_font != null:
		rtl.add_theme_font_override("normal_font", _code_font)
		rtl.add_theme_font_override("bold_font", _code_font)
		rtl.add_theme_font_override("italics_font", _code_font)
	rtl.add_theme_constant_override("line_separation", maxi(1, _px(2.0)))
	col.add_child(rtl)

	parent.add_child(panel)


func _add_quote(parent: Control, block) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var sb := StyleBoxFlat.new()
	sb.bg_color = _tint(_font_color, 0.035)
	sb.border_width_left = 3
	sb.border_color = _tint(_accent, 0.85)
	sb.content_margin_left = _px(10.0)
	sb.content_margin_right = _px(8.0)
	sb.content_margin_top = _px(6.0)
	sb.content_margin_bottom = _px(6.0)
	panel.add_theme_stylebox_override("panel", sb)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", _px(4.0))
	panel.add_child(col)

	_quote_depth += 1
	for child_block in block.children:
		add_block(col, child_block)
	_quote_depth -= 1

	parent.add_child(panel)


func _add_list(parent: Control, block) -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", _px(3.0))
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	for idx in block.items.size():
		var item: Dictionary = block.items[idx]
		var level: int = int(item.get("level", 0))
		var raw_text := str(item.get("text", ""))
		if raw_text.strip_edges() == "":
			continue

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", _px(6.0))
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		if level > 0:
			var indent := Control.new()
			indent.custom_minimum_size = Vector2(level * _px(16.0), 0)
			row.add_child(indent)

		var bullet := Label.new()
		bullet.text = _bullet_text(item, idx)
		bullet.custom_minimum_size = Vector2(_px(20.0), 0)
		bullet.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		bullet.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		bullet.add_theme_font_size_override("font_size", _body_size)
		bullet.add_theme_color_override("font_color", _tint(_font_color, 0.75))
		row.add_child(bullet)

		var body := str(item.get("text", ""))
		body = _strip_task_box(body)
		var bb := MdParser.inline_bbcode(body)
		if _quote_depth > 0:
			bb = "[color=%s]%s[/color]" % [MUTED_HEX, bb]
		var rtl := _rtl(bb, _body_size)
		rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(rtl)

		col.add_child(row)

	parent.add_child(col)


func _bullet_text(item: Dictionary, idx: int) -> String:
	var raw := str(item.get("text", ""))
	if _task_state(raw) >= 0:
		return "☑" if _task_state(raw) == 1 else "☐"
	if bool(item.get("ordered", false)):
		var number: int = int(item.get("number", idx + 1))
		return "%d." % number
	return "•"


func _strip_task_box(text: String) -> String:
	var s := text.strip_edges()
	if s.begins_with("[ ] ") or s.begins_with("[x] ") or s.begins_with("[X] "):
		return s.substr(4)
	return text


func _task_state(text: String) -> int:
	var s := text.strip_edges()
	if s.begins_with("[ ] "):
		return 0
	if s.begins_with("[x] ") or s.begins_with("[X] "):
		return 1
	return -1


func _add_table(parent: Control, block) -> void:
	if block.rows.is_empty():
		return
	var header_row: PackedStringArray = block.rows[0]
	var columns: int = header_row.size()
	if columns <= 0:
		return

	var grid := GridContainer.new()
	grid.columns = columns
	grid.add_theme_constant_override("h_separation", 0)
	grid.add_theme_constant_override("v_separation", 0)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	for r in range(block.rows.size()):
		var row: PackedStringArray = block.rows[r]
		var is_head: bool = r == 0
		for c in columns:
			var cell_text := ""
			if c < row.size():
				cell_text = row[c]

			var cell := PanelContainer.new()
			cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cell.size_flags_vertical = Control.SIZE_EXPAND_FILL

			var sb := StyleBoxFlat.new()
			sb.bg_color = _tint(_font_color, 0.07) if is_head else Color(0, 0, 0, 0)
			sb.border_color = _tint(_font_color, 0.16)
			sb.border_width_bottom = 1
			if c == 0:
				sb.border_width_left = 1
			if c == columns - 1:
				sb.border_width_right = 1
			if is_head:
				sb.border_width_top = 1
			sb.content_margin_left = _px(8.0)
			sb.content_margin_right = _px(8.0)
			sb.content_margin_top = _px(5.0)
			sb.content_margin_bottom = _px(5.0)
			cell.add_theme_stylebox_override("panel", sb)

			var bb := MdParser.inline_bbcode(cell_text)
			if is_head:
				bb = "[b]" + bb + "[/b]"
			var align := "left"
			if c < block.aligns.size():
				align = block.aligns[c]
			if align == "center":
				bb = "[center]" + bb + "[/center]"
			elif align == "right":
				bb = "[right]" + bb + "[/right]"
			if bb.strip_edges() == "":
				bb = " "

			var rtl := _rtl(bb, _cell_size)
			rtl.custom_minimum_size = Vector2(_px(56.0), 0)
			cell.add_child(rtl)
			grid.add_child(cell)

	parent.add_child(grid)


func _add_hr(parent: Control) -> void:
	var holder := MarginContainer.new()
	holder.add_theme_constant_override("margin_top", _px(4.0))
	holder.add_theme_constant_override("margin_bottom", _px(4.0))
	var line := ColorRect.new()
	line.color = _tint(_font_color, 0.2)
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_child(line)
	parent.add_child(holder)


func _add_image(parent: Control, block) -> void:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", _px(4.0))
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var src: String = str(block.src)
	var is_remote: bool = src.begins_with("http://") or src.begins_with("https://")
	var texture := _resolve_texture(src)

	if texture != null:
		var rect := _make_texture_rect()
		rect.texture = texture
		col.add_child(rect)
	elif is_remote:
		var rect2 := _make_texture_rect()
		rect2.custom_minimum_size = Vector2(0, _px(48.0))
		col.add_child(rect2)
		var hint := Label.new()
		hint.text = "正在加载图片：%s" % src
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.add_theme_font_size_override("font_size", _small_size())
		hint.add_theme_color_override("font_color", MUTED_COLOR)
		col.add_child(hint)
		if _on_image_request.is_valid():
			_on_image_request.call(rect2, src, hint)
	else:
		var miss := Label.new()
		miss.text = "图片无法加载：%s" % src
		miss.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		miss.add_theme_font_size_override("font_size", _small_size())
		miss.add_theme_color_override("font_color", MUTED_COLOR)
		col.add_child(miss)

	if block.alt.strip_edges() != "":
		var caption := Label.new()
		caption.text = block.alt
		caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.add_theme_font_size_override("font_size", _small_size())
		caption.add_theme_color_override("font_color", MUTED_COLOR)
		col.add_child(caption)

	parent.add_child(col)


# ---------------------------------------------------------------------------
# 控件工厂
# ---------------------------------------------------------------------------

func _rtl(bbcode: String, font_size: int) -> RichTextLabel:
	var rtl := RichTextLabel.new()
	rtl.bbcode_enabled = true
	rtl.fit_content = true
	rtl.scroll_active = false
	rtl.selection_enabled = true
	rtl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rtl.add_theme_font_size_override("normal_font_size", font_size)
	rtl.add_theme_font_size_override("bold_font_size", font_size)
	rtl.add_theme_font_size_override("italics_font_size", font_size)
	rtl.add_theme_font_size_override("bold_italics_font_size", font_size)
	rtl.add_theme_font_size_override("mono_font_size", maxi(font_size - 1, 9))
	if _code_font != null:
		rtl.add_theme_font_override("mono_font", _code_font)
	rtl.text = bbcode
	if _on_link.is_valid():
		rtl.meta_clicked.connect(_on_link)
	return rtl


func _make_texture_rect() -> TextureRect:
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return rect


# ---------------------------------------------------------------------------
# 资源 / 样式辅助
# ---------------------------------------------------------------------------

func _resolve_texture(src: String) -> Texture2D:
	var path := src.strip_edges().replace("\\", "/")
	if path == "":
		return null

	if path.begins_with("res://") or path.begins_with("user://"):
		if ResourceLoader.exists(path):
			var res := ResourceLoader.load(path)
			if res is Texture2D:
				return res
			if res is Image:
				return ImageTexture.create_from_image(res)
		return _load_texture_from_file(ProjectSettings.globalize_path(path))

	if path.begins_with("file://"):
		return _load_texture_from_file(path.trim_prefix("file://"))

	# 网络图片由上层异步下载
	if path.contains("://"):
		return null

	if path.is_absolute_path() or path.contains(":/"):
		return _load_texture_from_file(path)

	if _base_dir != "":
		return _resolve_texture(_base_dir.path_join(path).simplify_path())

	return null


func _load_texture_from_file(path: String) -> Texture2D:
	if not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	if img.load(path) != OK:
		return null
	return ImageTexture.create_from_image(img)


func _resolve_code_font(explicit = null) -> Font:
	if explicit is Font:
		return explicit
	if _theme != null and _theme.has_font("mono_font", "RichTextLabel"):
		return _theme.get_font("mono_font", "RichTextLabel")
	var sys := SystemFont.new()
	sys.font_names = PackedStringArray(["JetBrains Mono", "Cascadia Mono", "Consolas", "Menlo", "DejaVu Sans Mono", "monospace"])
	return sys


func _pick_color(names: Array, theme_type: String, fallback: Color) -> Color:
	if _theme != null:
		for name in names:
			if _theme.has_color(name, theme_type):
				return _theme.get_color(name, theme_type)
	return fallback


func _tint(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, alpha)
