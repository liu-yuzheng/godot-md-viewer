@tool
extends SyntaxHighlighter
## Markdown 语法着色器，给编辑模式里的 CodeEdit 用
##
## Godot 的 SyntaxHighlighter 只能「按列上色」，没有字重、没有字体族，所以这里
## 全部靠颜色区分：标题取编辑器强调色、行内代码偏绿、强调偏橙、链接偏蓝、
## 标记符（# > - `）压成灰色。配色按编辑器主题的明暗自动切换。
##
## 代码围栏（``` / ~~~）内部的整行都按代码色处理，围栏标记行本身用灰色。

const FALLBACK_TEXT := Color(0.82, 0.82, 0.82)

var _c_text := FALLBACK_TEXT
var _c_marker := Color(0.55, 0.55, 0.55)
var _c_heading := Color(0.45, 0.70, 1.00)
var _c_code := Color(0.45, 0.78, 0.52)
var _c_emphasis := Color(0.93, 0.66, 0.32)
var _c_link := Color(0.40, 0.72, 0.95)

## 每行是否位于代码围栏内：0 不在、1 在。行数变化时整体重建。
var _fence := PackedByteArray()
var _fence_count := -1

var _re_heading: RegEx
var _re_setext: RegEx
var _re_rule: RegEx
var _re_quote: RegEx
var _re_list: RegEx
var _re_task: RegEx
var _re_fence: RegEx
var _re_inline_code: RegEx
var _re_bold: RegEx
var _re_italic: RegEx
var _re_link: RegEx
var _re_url: RegEx


func _init() -> void:
	_re_heading = RegEx.create_from_string("^ {0,3}(#{1,6})(?:\\s|$)")
	_re_setext = RegEx.create_from_string("^ {0,3}(?:=+|-{2,})\\s*$")
	_re_rule = RegEx.create_from_string("^ {0,3}([-*_])(?:\\s*\\1){2,}\\s*$")
	_re_quote = RegEx.create_from_string("^ {0,3}(>+)")
	_re_list = RegEx.create_from_string("^(\\s*)([-*+]|\\d{1,9}[.)])(\\s+|$)")
	_re_task = RegEx.create_from_string("^\\s*(?:[-*+]|\\d{1,9}[.)])\\s+(\\[[ xX]\\])")
	_re_fence = RegEx.create_from_string("^\\s*(?:```|~~~)")
	_re_inline_code = RegEx.create_from_string("`[^`]+`")
	_re_bold = RegEx.create_from_string("\\*\\*[^*]+\\*\\*|__[^_]+__")
	_re_italic = RegEx.create_from_string("\\*[^*]+\\*|_[^_]+_")
	_re_link = RegEx.create_from_string("!?\\[[^\\]\\n]*\\]\\([^)\\n]*\\)")
	_re_url = RegEx.create_from_string("https?://[^\\s)<]+")


## 由阅读器在创建后调用，按编辑器主题推出一套配色
func setup(theme: Theme) -> void:
	if theme == null:
		return

	var text := FALLBACK_TEXT
	if theme.has_color("font_color", "TextEdit"):
		text = theme.get_color("font_color", "TextEdit")
	elif theme.has_color("font_color", "Label"):
		text = theme.get_color("font_color", "Label")
	_c_text = text

	var dark := text.v < 0.5

	if theme.has_color("accent_color", "Editor"):
		_c_heading = theme.get_color("accent_color", "Editor")
	else:
		_c_heading = Color(0.45, 0.70, 1.00) if dark else Color(0.10, 0.38, 0.72)

	_c_marker = Color(0.48, 0.50, 0.54) if dark else Color(0.52, 0.52, 0.55)
	_c_code = Color(0.45, 0.80, 0.55) if dark else Color(0.10, 0.45, 0.28)
	_c_emphasis = Color(0.95, 0.68, 0.32) if dark else Color(0.62, 0.34, 0.02)
	_c_link = Color(0.40, 0.75, 0.98) if dark else Color(0.03, 0.38, 0.68)


## 文本改了要清缓存，否则围栏内部判断会用到旧行
func _clear_highlighting_cache() -> void:
	_fence_count = -1


func _get_line_syntax_highlighting(line: int) -> Dictionary:
	var te := get_text_edit()
	if te == null or line < 0 or line >= te.get_line_count():
		return {}

	var text := te.get_line(line)
	if text.is_empty():
		return {}

	if _fence_count != te.get_line_count():
		_rebuild_fence(te)

	var colors := _colorize(text)
	if _re_fence.search(text) != null:
		_paint(colors, 0, text.length(), _c_marker)
	elif _fence_count > 0 and line < _fence.size() and _fence[line] == 1:
		_paint(colors, 0, text.length(), _c_code)
	else:
		_highlight_line(text, colors)

	return _pack(colors)


## 重建「每行是否在代码围栏内」的映射。只在行数变化或缓存被清时重算。
func _rebuild_fence(te: TextEdit) -> void:
	var count := te.get_line_count()
	_fence.resize(count)
	var inside := false
	for i in count:
		var marker := _re_fence.search(te.get_line(i)) != null
		_fence[i] = 1 if inside else 0
		if marker:
			inside = not inside
	_fence_count = count


func _colorize(text: String) -> PackedColorArray:
	var colors := PackedColorArray()
	colors.resize(text.length())
	colors.fill(_c_text)
	return colors


func _paint(colors: PackedColorArray, from: int, to: int, color: Color) -> void:
	var start := maxi(from, 0)
	var stop := mini(to, colors.size())
	for i in range(start, stop):
		colors[i] = color


func _highlight_line(text: String, colors: PackedColorArray) -> void:
	var line_len := text.length()

	var m := _re_heading.search(text)
	if m != null:
		_paint(colors, 0, line_len, _c_heading)
		_paint(colors, m.get_start(1), m.get_end(1), _c_marker)
		return

	if _re_setext.search(text) != null or _re_rule.search(text) != null:
		_paint(colors, 0, line_len, _c_marker)
		return

	m = _re_quote.search(text)
	if m != null:
		_paint(colors, m.get_start(1), m.get_end(1), _c_marker)

	for lm in _re_list.search_all(text):
		_paint(colors, lm.get_start(2), lm.get_end(2), _c_marker)
		break

	m = _re_task.search(text)
	if m != null:
		_paint(colors, m.get_start(1), m.get_end(1), _c_emphasis)

	for cm in _re_inline_code.search_all(text):
		_paint(colors, cm.get_start(0), cm.get_end(0), _c_code)
	for bm in _re_bold.search_all(text):
		_paint(colors, bm.get_start(0), bm.get_end(0), _c_emphasis)
	for im in _re_italic.search_all(text):
		_paint(colors, im.get_start(0), im.get_end(0), _c_emphasis)
	for km in _re_link.search_all(text):
		_paint(colors, km.get_start(0), km.get_end(0), _c_link)
	for um in _re_url.search_all(text):
		_paint(colors, um.get_start(0), um.get_end(0), _c_link)


## 把「逐字符颜色」压成 SyntaxHighlighter 要求的「列 → 颜色」区间表
func _pack(colors: PackedColorArray) -> Dictionary:
	var out := {}
	if colors.is_empty():
		return out
	var start := 0
	for i in range(1, colors.size()):
		if colors[i] != colors[start]:
			out[start] = {"color": colors[start]}
			start = i
	out[start] = {"color": colors[start]}
	return out
