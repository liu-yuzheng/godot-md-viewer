@tool
extends ResourceFormatLoader
## 让 ResourceLoader 认识 .md。
##
## 注册进 ResourceLoader 之后，编辑器文件系统会把 .md 当成「MdDoc 类型资源」，
## 双击时就会走自定义编辑器分派（EditorPlugin._handles / _edit），
## 于是预览直接出现在主编辑区，而不是侧边的一个 Dock 标签。

const MdDocScript = preload("md_doc.gd")

const EXTENSIONS := ["md", "markdown", "mdown"]


func _get_recognized_extensions() -> PackedStringArray:
	return PackedStringArray(EXTENSIONS)


func _handles_type(type: StringName) -> bool:
	# 空类型也要认：编辑器探测资源类型时传的是空串，只有认下来才轮得到
	# 下面的 _recognize_path 按扩展名筛选
	return type == &"" or type == &"MdDoc"


func _get_resource_type(path: String) -> String:
	if EXTENSIONS.has(path.get_extension().to_lower()):
		return "MdDoc"
	return ""


func _get_resource_script_class(path: String) -> String:
	if EXTENSIONS.has(path.get_extension().to_lower()):
		return "MdDoc"
	return ""


func _recognize_path(path: String, type: StringName) -> bool:
	# 注意：编辑器按扩展名探测时传进来的是空类型，这里必须放行，
	# 否则文件系统永远认不出 .md，双击也就不会分派给自定义编辑器
	if not EXTENSIONS.has(path.get_extension().to_lower()):
		return false
	return type == &"" or type == &"MdDoc"


func _exists(path: String) -> bool:
	return FileAccess.file_exists(path)


func _load(path: String, _original_path: String, _use_sub_threads: bool, _cache_mode: int) -> Variant:
	if not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	var doc: Resource = MdDocScript.new()
	doc.set("path", path)
	return doc
