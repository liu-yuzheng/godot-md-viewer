extends RefCounted
## Markdown 解析器（Godot 4.x）
##
## 只做"够用"的子集，目标是把 md 文本变成可供 UI 消费的块列表：
##   标题（ATX + Setext）、段落、行内格式、围栏代码块、引用、
##   有序/无序列表（含嵌套）、分割线、GFM 表格、独立图片。
## 明确不支持：HTML 块、脚注、数学公式、引用式链接（[a][b]）、目录锚点。
##
## 对外只暴露两个入口：
##   MdParser.parse(text)              -> Array[Block]
##   MdParser.inline_bbcode(text)      -> String（转成 RichTextLabel 的 BBCode）

const MUTED_HEX := "#8b8b8b"

## 行内图片出现在段落中间时，没有可靠的 BBCode 写法，
## 统一降级成"图标 + alt 文字"，至少不丢信息。
const INLINE_IMAGE_PREFIX := "🖼 "


class Block:
	## heading / paragraph / code / quote / list / table / hr / image
	var type: String = ""
	var level: int = 0                 # heading 级别 1..6
	var text: String = ""              # heading / paragraph 的原始行内文本
	var lang: String = ""              # code 的语言标记
	var code: String = ""              # code 的内容
	var ordered: bool = false          # list 是否有序
	var start: int = 1                 # 有序列表起始序号
	var items: Array = []              # list: [{level, ordered, number, text}]
	var rows: Array = []               # table: [[cell, cell, ...], ...]
	var aligns: Array = []             # table: ["left"/"center"/"right"]
	var children: Array = []           # quote: 递归解析出的子块
	var alt: String = ""               # image 替代文本
	var src: String = ""               # image 路径


# ---------------------------------------------------------------------------
# 入口：块级解析
# ---------------------------------------------------------------------------

static func parse(text: String) -> Array:
	var normalized := text.replace("\r\n", "\n").replace("\r", "\n")
	var lines: PackedStringArray = normalized.split("\n")
	var total := lines.size()
	var blocks: Array = []
	var i := 0

	while i < total:
		var line: String = lines[i]

		# 空行
		if line.strip_edges() == "":
			i += 1
			continue

		# 1. 围栏代码块
		var fence := _fence(line)
		if not fence.is_empty():
			var block := _blk("code")
			block.lang = fence["lang"]
			var marker: String = fence["marker"]
			var buf: PackedStringArray = []
			i += 1
			while i < total and not _is_closing_fence(lines[i], marker):
				buf.append(lines[i])
				i += 1
			if i < total:
				i += 1  # 吃掉结束围栏
			block.code = "\n".join(buf)
			blocks.append(block)
			continue

		# 2. ATX 标题
		var head := _heading(line)
		if not head.is_empty():
			var hb := _blk("heading")
			hb.level = head["level"]
			hb.text = head["text"]
			blocks.append(hb)
			i += 1
			continue

		# 3. 分割线
		if _is_hr(line):
			blocks.append(_blk("hr"))
			i += 1
			continue

		# 4. 引用块（递归解析内部内容）
		if line.strip_edges().begins_with(">"):
			var inner: PackedStringArray = []
			while i < total:
				var cur: String = lines[i]
				if cur.strip_edges() == "":
					# 引用内的空行：只有后面还是引用才继续
					if i + 1 < total and lines[i + 1].strip_edges().begins_with(">"):
						inner.append("")
						i += 1
						continue
					break
				if not cur.strip_edges().begins_with(">"):
					break
				inner.append(_strip_quote(cur))
				i += 1
			var qb := _blk("quote")
			qb.children = parse("\n".join(inner))
			blocks.append(qb)
			continue

		# 5. 列表
		if not _list_marker(line).is_empty():
			var res := _parse_list(lines, i)
			blocks.append(res[0])
			i = res[1]
			continue

		# 6. 表格
		if _looks_like_table(lines, i):
			var res2 := _parse_table(lines, i)
			blocks.append(res2[0])
			i = res2[1]
			continue

		# 7. 独立成行的图片
		var img := _image_block(line)
		if not img.is_empty():
			var ib := _blk("image")
			ib.alt = img["alt"]
			ib.src = img["src"]
			blocks.append(ib)
			i += 1
			continue

		# 8. Setext 标题：本行是普通文本，下一行是 === / --- 下划线
		#    必须在"收集段落"之前判定，否则下划线会被当成段落正文吞掉
		if i + 1 < total and _is_setext(lines[i + 1]):
			var sh := _blk("heading")
			sh.level = 1 if lines[i + 1].strip_edges().begins_with("=") else 2
			sh.text = line.strip_edges()
			blocks.append(sh)
			i += 2
			continue

		# 9. 段落
		var start := i
		var buf2: PackedStringArray = []
		while i < total:
			var cur2: String = lines[i]
			if cur2.strip_edges() == "":
				break
			if i > start and _starts_new_block(lines, i):
				break
			buf2.append(cur2.strip_edges(true, false))
			i += 1

		var para := _blk("paragraph")
		para.text = _join_soft_lines(buf2).strip_edges()
		blocks.append(para)

	return blocks


static func _blk(type_name: String) -> Block:
	var b := Block.new()
	b.type = type_name
	return b


# ---------------------------------------------------------------------------
# 块级判定工具
# ---------------------------------------------------------------------------

static func _starts_new_block(lines: PackedStringArray, i: int) -> bool:
	var line: String = lines[i]
	if line.strip_edges() == "":
		return true
	if not _fence(line).is_empty():
		return true
	if not _heading(line).is_empty():
		return true
	if _is_hr(line):
		return true
	if line.strip_edges().begins_with(">"):
		return true
	if not _list_marker(line).is_empty():
		return true
	if _looks_like_table(lines, i):
		return true
	if not _image_block(line).is_empty():
		return true
	return false


static func _fence(line: String) -> Dictionary:
	var s := line.strip_edges(true, false)
	if s.length() < 3:
		return {}
	var first := s.substr(0, 1)
	if first != "`" and first != "~":
		return {}
	if _run_length(s, 0, s.length(), first) < 3:
		return {}
	return {
		"marker": first,
		"lang": s.substr(3).strip_edges(),
	}


static func _is_closing_fence(line: String, marker: String) -> bool:
	var s := line.strip_edges()
	if s.length() < 3:
		return false
	for k in s.length():
		if s[k] != marker:
			return false
	return true


static func _heading(line: String) -> Dictionary:
	var s := line.strip_edges(true, false)
	var hashes := _run_length(s, 0, s.length(), "#")
	if hashes < 1 or hashes > 6:
		return {}
	if hashes < s.length():
		var next := s[hashes]
		if next != " " and next != "\t":
			return {}
	var text := s.substr(hashes).strip_edges()
	# 去掉结尾的装饰性 # （"## 标题 ##"），但保护 "C#" 这类内容
	var trimmed := text.rstrip("#")
	if trimmed != text and trimmed.length() > 1:
		var tail := trimmed.substr(trimmed.length() - 1)
		if tail == " " or tail == "\t":
			text = trimmed.strip_edges()
	if text.begins_with("\ufeff"):
		text = text.substr(1)
	return {"level": hashes, "text": text}


static func _is_setext(line: String) -> bool:
	var s := line.strip_edges().replace(" ", "").replace("\t", "")
	if s.length() < 3:
		return false
	if s.count("=") == s.length() or s.count("-") == s.length():
		return true
	return false


static func _is_hr(line: String) -> bool:
	var s := line.strip_edges().replace(" ", "").replace("\t", "")
	if s.length() < 3:
		return false
	var c := s.substr(0, 1)
	if c != "-" and c != "*" and c != "_":
		return false
	for k in s.length():
		if s[k] != c:
			return false
	return true


static func _strip_quote(line: String) -> String:
	var idx := line.find(">")
	if idx < 0:
		return line.strip_edges()
	var rest := line.substr(idx + 1)
	if rest.begins_with(" "):
		rest = rest.substr(1)
	return rest


static func _list_marker(line: String) -> Dictionary:
	var indent := _indent_of(line)
	var body := line.strip_edges(true, false)
	if body.strip_edges() == "":
		return {}
	var first := body.substr(0, 1)
	var text := ""
	var ordered := false
	var number := 1

	if first == "-" or first == "*" or first == "+":
		if body.length() > 1 and (body[1] == " " or body[1] == "\t"):
			text = body.substr(2)
		else:
			return {}
	elif "0123456789".contains(first):
		var k := 0
		while k < body.length() and "0123456789".contains(body[k]):
			k += 1
		if k >= body.length():
			return {}
		var sep := body[k]
		if sep != "." and sep != ")":
			return {}
		if k + 1 >= body.length():
			return {}
		if body[k + 1] != " " and body[k + 1] != "\t":
			return {}
		ordered = true
		number = int(body.substr(0, k))
		text = body.substr(k + 2)
	else:
		return {}

	return {
		"indent": indent,
		"ordered": ordered,
		"number": number,
		"text": text,
	}


static func _indent_of(line: String) -> int:
	var col := 0
	for k in line.length():
		var ch := line[k]
		if ch == " ":
			col += 1
		elif ch == "\t":
			col += 4
		else:
			break
	return col


# ---------------------------------------------------------------------------
# 列表
# ---------------------------------------------------------------------------

static func _parse_list(lines: PackedStringArray, start: int) -> Array:
	var total := lines.size()
	var block := _blk("list")
	var first := _list_marker(lines[start])
	block.ordered = first["ordered"]
	block.start = first["number"]
	var base_indent: int = first["indent"]
	var items: Array = []
	var i := start

	while i < total:
		var line: String = lines[i]

		# 空行：若后面还是同级列表项，视为松散列表继续
		if line.strip_edges() == "":
			var j := i + 1
			while j < total and lines[j].strip_edges() == "":
				j += 1
			if j < total:
				var peek := _list_marker(lines[j])
				if not peek.is_empty() and peek["indent"] >= base_indent:
					i = j
					continue
			break

		var marker := _list_marker(line)
		if not marker.is_empty():
			var extra: int = int(marker["indent"]) - base_indent
			var level: int = maxi(0, int(floor(float(extra) / 2.0)))
			items.append({
				"level": level,
				"ordered": marker["ordered"],
				"number": marker["number"],
				"text": marker["text"],
			})
			i += 1
			continue

		# 续行：必须有缩进，否则认为是列表结束了
		if not items.is_empty() and _indent_of(line) > base_indent:
			var last: Dictionary = items[items.size() - 1]
			last["text"] = String(last["text"]) + "\n" + line.strip_edges()
			items[items.size() - 1] = last
			i += 1
			continue

		break

	block.items = items
	return [block, i]


# ---------------------------------------------------------------------------
# 表格
# ---------------------------------------------------------------------------

static func _looks_like_table(lines: PackedStringArray, i: int) -> bool:
	if i + 1 >= lines.size():
		return false
	if not lines[i].contains("|"):
		return false
	return _is_table_sep(lines[i + 1])


static func _is_table_sep(line: String) -> bool:
	var s := line.strip_edges()
	if not s.contains("-"):
		return false
	var cells := _row_cells(s)
	if cells.is_empty():
		return false
	for cell in cells:
		var t := cell.strip_edges()
		if t.begins_with(":"):
			t = t.substr(1)
		if t.ends_with(":"):
			t = t.substr(0, t.length() - 1)
		if t.length() < 1:
			return false
		for k in t.length():
			if t[k] != "-":
				return false
	return true


static func _row_cells(line: String) -> PackedStringArray:
	var s := line.strip_edges()
	if s.begins_with("|"):
		s = s.substr(1)
	if s.ends_with("|") and not s.ends_with("\\|"):
		s = s.substr(0, s.length() - 1)
	var cells: PackedStringArray = []
	var cur := ""
	var k := 0
	while k < s.length():
		var ch := s[k]
		if ch == "\\" and k + 1 < s.length() and s[k + 1] == "|":
			cur += "|"
			k += 2
			continue
		if ch == "|":
			cells.append(cur.strip_edges())
			cur = ""
			k += 1
			continue
		cur += ch
		k += 1
	cells.append(cur.strip_edges())
	return cells


static func _parse_table(lines: PackedStringArray, i: int) -> Array:
	var block := _blk("table")
	var header := _row_cells(lines[i])
	var aligns: Array = []
	for cell in _row_cells(lines[i + 1]):
		var t := cell.strip_edges()
		if t.begins_with(":") and t.ends_with(":"):
			aligns.append("center")
		elif t.ends_with(":"):
			aligns.append("right")
		else:
			aligns.append("left")
	block.aligns = aligns
	block.rows.append(header)

	var j := i + 2
	while j < lines.size():
		var row_line: String = lines[j]
		if row_line.strip_edges() == "" or not row_line.contains("|"):
			break
		var row := _row_cells(row_line)
		while row.size() < header.size():
			row.append("")
		block.rows.append(row)
		j += 1

	return [block, j]


# ---------------------------------------------------------------------------
# 独立图片
# ---------------------------------------------------------------------------

static func _image_block(line: String) -> Dictionary:
	var s := line.strip_edges()
	if not s.begins_with("!["):
		return {}
	if not s.ends_with(")"):
		return {}
	var close := s.find("](")
	if close < 2:
		return {}
	var alt := s.substr(2, close - 2)
	var src := _clean_url(s.substr(close + 2, s.length() - close - 3))
	if src == "":
		return {}
	return {"alt": alt, "src": src}


# ---------------------------------------------------------------------------
# 段落软换行
# ---------------------------------------------------------------------------

static func _join_soft_lines(lines: PackedStringArray) -> String:
	var out := ""
	var prev_hard := false
	for idx in lines.size():
		var raw: String = lines[idx]
		var hard: bool = raw.ends_with("  ") or raw.ends_with("\\")
		var text := raw.strip_edges()
		if text.ends_with("\\"):
			text = text.substr(0, text.length() - 1).strip_edges()
		if out == "":
			out = text
		else:
			out += ("\n" if prev_hard else _soft_sep(out, text)) + text
		prev_hard = hard
	return out


## 中文之间软换行不补空格，更符合中文排版习惯。
static func _soft_sep(a: String, b: String) -> String:
	if a.length() > 0 and b.length() > 0:
		if _is_cjk(a.substr(a.length() - 1)) and _is_cjk(b.substr(0, 1)):
			return ""
	return " "


# ---------------------------------------------------------------------------
# 入口：行内 -> BBCode
# ---------------------------------------------------------------------------

static func inline_bbcode(text: String) -> String:
	return _inline(text, 0, text.length())


## 把纯文本转成"安全"的 BBCode：只转义 [ ，其余字符原样显示。
static func escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]")


static func _inline(s: String, from: int, to: int) -> String:
	var out := ""
	var i := from

	while i < to:
		var ch := s.substr(i, 1)

		# 反斜杠转义
		if ch == "\\" and i + 1 < to:
			out += _esc(s.substr(i + 1, 1))
			i += 2
			continue

		# 行内代码
		if ch == "`":
			var run := _run_length(s, i, to, "`")
			var close := _find_marker_run(s, i + run, to, "`", run)
			if close >= 0:
				out += "[code]" + escape_bbcode(s.substr(i + run, close - i - run)) + "[/code]"
				i = close + run
				continue
			out += "`"
			i += 1
			continue

		# 图片（段落中间出现时降级为 alt 文本）
		if ch == "!" and i + 1 < to and s.substr(i + 1, 1) == "[":
			var im := _scan_link(s, i + 1, to)
			if not im.is_empty():
				out += "[color=%s]%s%s[/color]" % [
					MUTED_HEX,
					INLINE_IMAGE_PREFIX,
					_plain(s.substr(im["label_start"], im["label_end"] - im["label_start"])),
				]
				i = im["end"]
				continue

		# 链接
		if ch == "[":
			var link := _scan_link(s, i, to)
			if not link.is_empty():
				var label := _inline(s, link["label_start"], link["label_end"])
				var url := _clean_url(s.substr(link["url_start"], link["url_end"] - link["url_start"]))
				var show := _link_fixup(label, url)
				out += "[url=%s]%s[/url]" % [_esc_attr(url), show]
				i = link["end"]
				continue
			out += "[lb]"
			i += 1
			continue

		# 自动链接 <https://...>
		if ch == "<":
			var gt := s.find(">", i + 1)
			if gt > i + 1 and gt < to:
				var inner := s.substr(i + 1, gt - i - 1)
				if inner.begins_with("http://") or inner.begins_with("https://") or inner.begins_with("mailto:"):
					out += "[url=%s]%s[/url]" % [_esc_attr(inner), _plain(inner)]
					i = gt + 1
					continue
			out += "<"
			i += 1
			continue

		# 强调 / 删除线
		if ch == "*" or ch == "_" or ch == "~":
			var em := _scan_emphasis(s, i, to, ch)
			if not em.is_empty():
				var open_len: int = em["open"]
				var inner2 := _inline(s, i + open_len, em["close"])
				if ch == "~":
					out += "[s]" + inner2 + "[/s]"
				elif open_len == 1:
					out += "[i]" + inner2 + "[/i]"
				elif open_len == 2:
					out += "[b]" + inner2 + "[/b]"
				else:
					out += "[b][i]" + inner2 + "[/i][/b]"
				i = em["close"] + open_len
				continue

		out += _esc(ch)
		i += 1

	return out


## 链接文字统一加上颜色 + 下划线，否则在编辑器里看不出是链接。
static func _link_fixup(label: String, url: String) -> String:
	var color := "#4f9df3"
	if url.begins_with("#"):
		color = MUTED_HEX
	return "[color=%s][u]%s[/u][/color]" % [color, label]


static func _scan_link(s: String, i: int, to: int) -> Dictionary:
	if i >= to or s.substr(i, 1) != "[":
		return {}
	var depth := 0
	var k := i
	var label_end := -1
	while k < to:
		var ch := s.substr(k, 1)
		if ch == "\\":
			k += 2
			continue
		if ch == "[":
			depth += 1
		elif ch == "]":
			depth -= 1
			if depth == 0:
				label_end = k
				break
		k += 1
	if label_end < 0 or label_end + 2 >= to:
		return {}
	if s.substr(label_end + 1, 1) != "(":
		return {}
	var d2 := 0
	var m := label_end + 1
	var url_end := -1
	while m < to:
		var ch2 := s.substr(m, 1)
		if ch2 == "(":
			d2 += 1
		elif ch2 == ")":
			d2 -= 1
			if d2 == 0:
				url_end = m
				break
		m += 1
	if url_end < 0:
		return {}
	return {
		"label_start": i + 1,
		"label_end": label_end,
		"url_start": label_end + 2,
		"url_end": url_end,
		"end": url_end + 1,
	}


## 返回 {open, close}；open 是开标记长度，close 是闭标记起始下标。
static func _scan_emphasis(s: String, i: int, to: int, marker: String) -> Dictionary:
	var run := _run_length(s, i, to, marker)
	if marker == "~" and run < 2:
		return {}
	if run < 1 or run > 3:
		return {}
	var after := i + run
	if after >= to:
		return {}
	var nxt := s.substr(after, 1)
	if nxt == " " or nxt == "\t" or nxt == "\n":
		return {}
	# 词内下划线（snake_case_name）不当强调
	if marker == "_" and i > 0 and _is_word(s.substr(i - 1, 1)):
		return {}

	var close := _find_marker_run(s, after, to, marker, run)
	if close < 0 or close == after:
		return {}
	var before := s.substr(close - 1, 1)
	if before == " " or before == "\t" or before == "\n":
		return {}
	return {"open": run, "close": close}


static func _run_length(s: String, from: int, to: int, marker: String) -> int:
	var k := from
	while k < to and s.substr(k, 1) == marker:
		k += 1
	return k - from


## 寻找长度 >= want 的同种标记串，跳过转义与行内代码。
static func _find_marker_run(s: String, from: int, to: int, marker: String, want: int) -> int:
	var k := from
	while k < to:
		var ch := s.substr(k, 1)
		if ch == "\\":
			k += 2
			continue
		if ch == marker:
			var r := _run_length(s, k, to, marker)
			if r >= want:
				return k
			k += r
			continue
		k += 1
	return -1


static func _clean_url(raw: String) -> String:
	var u := raw.strip_edges()
	if u.begins_with("<"):
		var gt := u.find(">")
		if gt > 0:
			u = u.substr(1, gt - 1).strip_edges()
	var sp := u.find(" ")
	if sp > 0:
		u = u.substr(0, sp)
	return u


## Godot 的 RichTextLabel 只把 [ 当特殊字符，& < > 都是普通文本，
## 所以这里只转义 [ ，不要再套 HTML 实体（否则会显示成 &amp; 这种字面量）。
static func _esc(ch: String) -> String:
	if ch == "[":
		return "[lb]"
	return ch


static func _plain(text: String) -> String:
	return text.replace("[", "[lb]")


static func _esc_attr(url: String) -> String:
	var u := url.replace("[", "%5B").replace("]", "%5D").replace("\"", "%22")
	return u


# ---------------------------------------------------------------------------
# 字符判定
# ---------------------------------------------------------------------------

static func _is_word(ch: String) -> bool:
	if ch.length() != 1:
		return false
	if "0123456789".contains(ch):
		return true
	return ch.to_lower() != ch.to_upper()


static func _is_cjk(ch: String) -> bool:
	if ch.length() != 1:
		return false
	var code := ch.unicode_at(0)
	if code >= 0x4E00 and code <= 0x9FFF:
		return true
	if code >= 0x3400 and code <= 0x4DBF:
		return true
	if code >= 0x3000 and code <= 0x303F:
		return true
	if code >= 0xFF00 and code <= 0xFFEF:
		return true
	return false
